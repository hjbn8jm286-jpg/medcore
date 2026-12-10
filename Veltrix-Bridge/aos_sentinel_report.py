#!/usr/bin/env python3
"""SENTINEL S4 · Telegram 主动汇报 + P0–P3 通知控制。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
PREF = ROOT / 'aos' / 'sentinel' / 'notify_pref.json'
OUTBOX = ROOT / 'aos' / 'sentinel' / 'reports.jsonl'
DEDUP = ROOT / 'aos' / 'sentinel' / 'notify_dedup.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)


def prefs() -> dict:
    if PREF.is_file():
        return json.loads(PREF.read_text(encoding='utf-8'))
    p = {
        'dnd_hours': [],  # e.g. [23,0,1,2,3,4,5,6]
        'min_interval_sec': {'P0': 0, 'P1': 60, 'P2': 900, 'P3': 3600},
        'enabled': True,
    }
    _write(PREF, p)
    return p


def _dedup_ok(key: str, priority: str) -> bool:
    d = {}
    if DEDUP.is_file():
        try:
            d = json.loads(DEDUP.read_text(encoding='utf-8'))
        except Exception:
            d = {}
    last = d.get(key)
    pref = prefs()
    min_i = int((pref.get('min_interval_sec') or {}).get(priority) or 60)
    if last and min_i > 0:
        try:
            prev = datetime.fromisoformat(last.replace('Z', '+00:00'))
            if (datetime.now(timezone.utc) - prev).total_seconds() < min_i:
                return False
        except ValueError:
            pass
    d[key] = now()
    if len(d) > 400:
        d = dict(list(d.items())[-250:])
    _write(DEDUP, d)
    return True


def _tg_send(text: str, reply_markup: dict | None = None) -> bool:
    try:
        from pathlib import Path as P
        import aos_telegram as tg
        token = (P.home() / '.veltrix-aos-telegram-bot-token').read_text().strip()
        cfg = tg.load_cfg()
        chats = cfg.get('allowed_chat_ids') or []
        if not token or not chats:
            return False
        for c in chats[:3]:
            tg.send(token, int(c), text[:3500], reply_markup=reply_markup)
        return True
    except Exception:
        return False


def notify(priority: str, title: str, body: str, *, dedupe_key: str | None = None,
           force: bool = False, reply_markup: dict | None = None) -> dict:
    pref = prefs()
    if not pref.get('enabled') and not force:
        return {'ok': False, 'skipped': True, 'reason': 'disabled'}
    hour = datetime.now().hour
    if priority != 'P0' and hour in (pref.get('dnd_hours') or []) and not force:
        return {'ok': False, 'skipped': True, 'reason': 'dnd'}
    key = dedupe_key or f'{priority}:{title}'
    if not force and not _dedup_ok(key, priority):
        return {'ok': True, 'deduped': True}
    entry = {'priority': priority, 'title': title, 'body': body[:2000], 'at': now()}
    OUTBOX.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with OUTBOX.open('a', encoding='utf-8') as f:
        f.write(json.dumps(entry, ensure_ascii=False) + '\n')
    # P3 go to digest only unless force
    sent = False
    text = f"[{priority}] {title}\n{body[:1500]}" if priority in ('P0', 'P1') or force else (
        f"[{priority}] {title}\n{body[:1200]}" if priority == 'P2' else '')
    if text:
        sent = _tg_send(text, reply_markup=reply_markup)
    return {'ok': True, 'telegram': sent, 'entry': entry}


def _liberty_body(depth: str, title: str) -> str:
    """中文可读汇报；无真实进展时如实说明，不编造。"""
    try:
        from aos_liberty_report import render
        from aos_liberty_schedule import summary_zh
        r = render(depth)
        body = f"{title}\n\n{r.get('reply') or ''}"
        if depth == 'strategy':
            body += '\n\n' + summary_zh()
        return body
    except Exception:
        return title + '\n（详细报告模块暂不可用，见 SENTINEL 原始摘要。）'


def morning_brief() -> dict:
    body = _liberty_body('normal', '🌅 VELTRIX 晨报')
    # 附加候选任务（真实池）
    try:
        from aos_sentinel_pool import list_tasks
        sug = list_tasks(status='auto_approved', limit=5).get('tasks') or []
        await_u = list_tasks(status='await_user', limit=5).get('tasks') or []
        extra = ['', '今日建议任务：']
        if sug:
            for t in sug[:3]:
                extra.append(f"· {t.get('title')}")
        else:
            extra.append('· 暂无已自动批准的候选（如实，非编造）。')
        if await_u:
            extra.append('待你决定：')
            for t in await_u[:3]:
                extra.append(f"· {t.get('title')}")
        body += '\n'.join(extra)
    except Exception:
        pass
    return notify('P3', '每日晨报', body, dedupe_key='morning:' + now()[:10], force=True)


def evening_brief() -> dict:
    body = _liberty_body('normal', '🌙 VELTRIX 晚报')
    try:
        from aos_sentinel_pool import list_tasks
        done = list_tasks(status='done', limit=10).get('tasks') or []
        extra = ['', f'近期完成登记：{len(done)} 项']
        if done:
            for t in done[:5]:
                title = t.get('title') or t.get('id')
                extra.append(f'· {title}')
        else:
            extra.append('· 今日尚无完成记录；若周期空闲属实，不编造成果。')
        body += '\n'.join(extra)
    except Exception:
        pass
    return notify('P3', '每日晚报', body, dedupe_key='evening:' + now()[:10], force=True)


def weekly_brief() -> dict:
    body = _liberty_body('strategy', '📅 VELTRIX 战略周报')
    return notify('P3', '每周战略报告', body,
                  dedupe_key='weekly:' + now()[:10], force=True)


def decision_request(task: dict, *, channel: str = 'prod') -> dict:
    """高风险/待批任务：生成正式审批票 + 四按钮消息；测试渠不进生产队列。"""
    import aos_approval
    # 合成/验收任务强制 test 渠
    if task.get('synthetic') or task.get('channel') == 'test' or str(task.get('id') or '').startswith('ST-test'):
        channel = 'test'
    if channel == 'test':
        # 测试隔离：写票但不混入正式通知队列（除非显式 force_notify）
        ticket = aos_approval.ensure_ticket_for_sentinel_task(task, channel='test')
        return {
            'ok': bool(ticket.get('ok')),
            'channel': 'test',
            'ticket_id': ticket.get('id'),
            'telegram': False,
            'isolated': True,
            'message': aos_approval.format_message(ticket) if ticket.get('ok') else ticket,
        }
    ticket = aos_approval.ensure_ticket_for_sentinel_task(task, channel='prod')
    if not ticket.get('ok'):
        return {
            'ok': False,
            'error': ticket.get('error'),
            'missing': ticket.get('missing'),
            'note': '缺少必要信息的高风险任务不得执行',
        }
    # 回写任务字段，避免消息里出现 None
    try:
        from aos_sentinel_pool import update_status
        update_status(
            task['id'], task.get('status') or 'await_user',
            approval_ticket=ticket['id'],
            reason=ticket.get('reason'),
            impact=ticket.get('impact'),
            rollback=ticket.get('rollback'),
            operation=ticket.get('operation'),
        )
    except Exception:
        pass
    body = aos_approval.format_message(ticket)
    markup = aos_approval.inline_keyboard(ticket)
    return notify(
        'P1', '主动决策请求', body,
        dedupe_key=f"decide:{ticket.get('id')}", force=True,
        reply_markup=markup,
    ) | {'ticket_id': ticket.get('id'), 'channel': 'prod'}


def after_cycle_report(cycle: dict) -> dict:
    executed = cycle.get('executed') or []
    await_user = cycle.get('await_user') or []
    out = {}
    if cycle.get('idle'):
        return {'ok': True, 'idle': True, 'note': '无有效任务，低消耗待机，不发心跳'}
    # 普通完成通知合并，禁止刷屏
    try:
        from aos_liberty_schedule import load as sched_load
        merge = bool((sched_load() or {}).get('merge_task_done', True))
    except Exception:
        merge = True
    ok_ex = [ex for ex in executed if ex.get('ok')]
    if ok_ex:
        if merge and len(ok_ex) > 1:
            lines = [f'本轮完成 {len(ok_ex)} 项：']
            for ex in ok_ex[:8]:
                lines.append(f"· {ex.get('title') or ex.get('task_id') or '任务'}")
            out['done'] = notify('P2', '自主任务完成（合并）', '\n'.join(lines),
                                 dedupe_key=f"done-batch:{now()[:13]}")
        else:
            for ex in ok_ex[:5]:
                title = ex.get('title') or ex.get('task_id') or '任务'
                out['done'] = notify(
                    'P2', '自主任务完成', f'已完成：{title}',
                    dedupe_key=f"done:{ex.get('task_id')}")
    if await_user:
        from aos_sentinel_pool import load
        pool = load()
        for tid in await_user[:3]:
            t = pool['tasks'].get(tid)
            if t:
                out[tid] = decision_request(t)
    if cycle.get('steps', {}).get('load_shed'):
        out['shed'] = notify('P1', '资源压力：已降低自主负载', '已限制低价值自主任务',
                             dedupe_key='shed:' + now()[:13])
    return {'ok': True, 'reports': out}
