#!/usr/bin/env python3
"""夜莺 N7 · 主动反馈（授权策略下；去重心跳）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
CFG = ROOT / 'aos' / 'nexus' / 'notify_policy.json'
OUTBOX = ROOT / 'aos' / 'nexus' / 'notify_outbox.jsonl'
DEDUP = ROOT / 'aos' / 'nexus' / 'notify_dedup.json'

DEFAULT_POLICY = {
    'enabled': True,
    'channels': ['telegram', 'local'],
    'events': {
        'task_completed': True,
        'major_progress': True,
        'handoff_ok': True,
        'severe_fault': True,
        'resource_pressure': True,
        'need_approval': True,
        'test_failed': True,
        'dupe_risk': True,
        'feature_loss_risk': True,
        'daily_brief': True,
    },
    'min_interval_sec': 60,
    'heartbeat': False,
}


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)


def policy() -> dict:
    if CFG.is_file():
        try:
            return {**DEFAULT_POLICY, **json.loads(CFG.read_text(encoding='utf-8'))}
        except (OSError, ValueError):
            pass
    _write(CFG, DEFAULT_POLICY)
    return dict(DEFAULT_POLICY)


def _dedup_load() -> dict:
    if DEDUP.is_file():
        try:
            return json.loads(DEDUP.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {}


def notify(kind: str, title: str, body: str, *, project_id: str | None = None,
           dedupe_key: str | None = None, force: bool = False) -> dict:
    pol = policy()
    if not pol.get('enabled') and not force:
        return {'ok': False, 'error': 'notify_disabled'}
    events = pol.get('events') or {}
    if kind not in events and not force:
        return {'ok': False, 'error': 'unknown_kind'}
    if events.get(kind) is False and not force:
        return {'ok': False, 'skipped': True, 'reason': 'kind_disabled'}
    if kind == 'heartbeat' and not pol.get('heartbeat'):
        return {'ok': False, 'skipped': True, 'reason': 'no_heartbeat'}

    dk = dedupe_key or f'{kind}:{title}:{project_id}'
    ded = _dedup_load()
    last = ded.get(dk)
    if last and not force:
        try:
            from datetime import datetime as dt
            prev = dt.fromisoformat(last.replace('Z', '+00:00'))
            age = (datetime.now(timezone.utc) - prev).total_seconds()
            if age < int(pol.get('min_interval_sec') or 60):
                return {'ok': True, 'deduped': True}
        except ValueError:
            pass

    entry = {
        'kind': kind, 'title': title, 'body': body[:2000],
        'project_id': project_id, 'at': now(), 'channels': pol.get('channels'),
    }
    OUTBOX.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with OUTBOX.open('a', encoding='utf-8') as f:
        f.write(json.dumps(entry, ensure_ascii=False) + '\n')
    ded[dk] = now()
    if len(ded) > 500:
        ded = dict(list(ded.items())[-300:])
    _write(DEDUP, ded)

    # 尝试推 Telegram（失败不阻断）
    pushed = False
    if 'telegram' in (pol.get('channels') or []):
        try:
            from pathlib import Path
            import aos_telegram as tg
            token_path = Path.home() / '.veltrix-aos-telegram-bot-token'
            token = token_path.read_text(encoding='utf-8').strip() if token_path.is_file() else ''
            cfg = tg.load_cfg()
            chats = cfg.get('allowed_chat_ids') or []
            if token and chats:
                text = f"📣 {title}\n{body[:1500]}"
                for cid in chats[:3]:
                    tg.send(token, int(cid), text)
                pushed = True
        except Exception:
            pushed = False
    return {'ok': True, 'entry': entry, 'telegram': pushed}


def daily_brief() -> dict:
    lines = ['📋 VELTRIX 每日简报', '']
    try:
        from aos_nexus_state import recent_events
        evs = recent_events(limit=15).get('events', [])
        lines.append(f'近况事件：{len(evs)} 条')
        for e in evs[-5:]:
            lines.append(f"· {e.get('type')} @{e.get('project_id') or '-'}")
    except Exception:
        pass
    try:
        from aos_nexus_handoff import list_pending
        n = list_pending(limit=10).get('n', 0)
        lines.append(f'待交接：{n}')
    except Exception:
        pass
    try:
        from aos_nexus_bus import offline_pending
        for a in ('cursor', 'codex', 'deepseek'):
            lines.append(f"{a} 待读消息：{offline_pending(a).get('pending', 0)}")
    except Exception:
        pass
    body = '\n'.join(lines)
    return notify('daily_brief', '每日工作简报', body, dedupe_key='daily:' + now()[:10])


def capability_catalog() -> dict:
    """真实能力目录（基于 Feature Registry + 模块探测）。"""
    caps = []
    try:
        from aos_nexus_features import load
        reg = load('veltrix-aos')
        for f in reg.get('features', {}).values():
            if f.get('status') in ('implemented', 'partial', 'unverified'):
                caps.append({
                    'name': f.get('name'),
                    'status': f.get('status'),
                    'how': f"功能 {f.get('id')} · {f.get('description')}",
                    'example': _example_for(f.get('name') or ''),
                })
    except Exception:
        pass
    # 保底 NL 能力
    caps.extend([
        {'name': '自然语言指挥', 'status': 'implemented',
         'how': '直接说想做什么', 'example': '今天 MedCore 开发得怎么样了？'},
        {'name': '任务转交', 'status': 'implemented',
         'how': '指定 AI 接手', 'example': '让 Codex 接手 Cursor 刚才没完成的任务'},
        {'name': '能力查询', 'status': 'implemented',
         'how': '问系统能做什么', 'example': '你现在能帮我做什么？'},
        {'name': '语音指令', 'status': 'implemented',
         'how': 'Telegram 直接发语音，先回显识别再执行', 'example': '（语音）继续昨天的工作'},
    ])
    # 去重 by name
    seen = set()
    uniq = []
    for c in caps:
        n = c.get('name')
        if n in seen:
            continue
        seen.add(n)
        uniq.append(c)
    return {'ok': True, 'n': len(uniq), 'capabilities': uniq}


def _example_for(name: str) -> str:
    n = name.lower()
    if 'telegram' in n or 'goal' in n:
        return '帮我做一个小工具：统计目录大小'
    if 'media' in n or 'x ' in n or name.startswith('X'):
        return '准备一条关于 VELTRIX 的推文草稿'
    if 'rd' in n or '研发' in n:
        return '扫描 Bridge 里的待修缺陷并开隔离分支'
    if 'handoff' in n or '交接' in n:
        return '让 Codex 接手 Cursor 的任务'
    if 'health' in n or '资源' in n:
        return '检查一下我的电脑，看看哪些系统可以关掉'
    return f'关于「{name}」你能怎么帮我？'
