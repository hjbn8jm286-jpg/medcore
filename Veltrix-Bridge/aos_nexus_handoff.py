#!/usr/bin/env python3
"""夜莺 N4 · 标准化交接包 + 六向双向接管。"""
from __future__ import annotations

import json
import subprocess
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
HANDOFF = ROOT / 'aos' / 'nexus' / 'handoffs'
AGENTS = ('cursor', 'codex', 'deepseek')
PAIRS = {(a, b) for a in AGENTS for b in AGENTS if a != b}


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def _git_snapshot(cwd: Path | None) -> dict:
    if not cwd or not (cwd / '.git').exists() and not Path(cwd).is_dir():
        return {}
    out = {'cwd': str(cwd)}
    try:
        out['branch'] = subprocess.check_output(
            ['git', '-C', str(cwd), 'rev-parse', '--abbrev-ref', 'HEAD'],
            text=True, timeout=8).strip()
        out['commit'] = subprocess.check_output(
            ['git', '-C', str(cwd), 'rev-parse', '--short', 'HEAD'],
            text=True, timeout=8).strip()
        out['dirty'] = subprocess.check_output(
            ['git', '-C', str(cwd), 'status', '--porcelain'],
            text=True, timeout=8).strip().splitlines()[:80]
        out['diff_stat'] = subprocess.check_output(
            ['git', '-C', str(cwd), 'diff', '--stat'],
            text=True, timeout=8).strip()[:2000]
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired, FileNotFoundError):
        pass
    return out


def create_pack(*, from_agent: str, to_agent: str, project_id: str,
                user_request: str, goal: str, done: list, remaining: list,
                cwd: str | None = None, files_modified: list | None = None,
                commands_run: list | None = None, test_results: list | None = None,
                errors: list | None = None, failed_approaches: list | None = None,
                next_steps: list | None = None, acceptance: list | None = None,
                budget: dict | None = None, feature_refs: list | None = None,
                memory_refs: list | None = None, user_constraints: list | None = None,
                task_id: str | None = None, lease_id: str | None = None) -> dict:
    from_agent = from_agent.lower()
    to_agent = to_agent.lower()
    if (from_agent, to_agent) not in PAIRS:
        return {'ok': False, 'error': 'invalid_pair', 'allowed_pairs': sorted(PAIRS)}
    git = _git_snapshot(Path(cwd) if cwd else None)
    hid = uuid.uuid4().hex[:16]
    pack = {
        'schema': 'veltrix.nexus.handoff/v1',
        'id': hid,
        'from': from_agent,
        'to': to_agent,
        'project_id': project_id,
        'task_id': task_id,
        'lease_id': lease_id,
        'at': now(),
        'status': 'pending',
        # 18 字段
        '1_user_request': user_request,
        '2_goal': goal,
        '3_user_constraints': user_constraints or [],
        '4_done': done or [],
        '5_remaining': remaining or [],
        '6_cwd': cwd or git.get('cwd'),
        '7_git': {'branch': git.get('branch'), 'commit': git.get('commit')},
        '8_uncommitted': git.get('dirty') or [],
        '9_files_modified': files_modified or [],
        '10_commands_run': commands_run or [],
        '11_test_results': test_results or [],
        '12_errors': errors or [],
        '13_failed_approaches': failed_approaches or [],
        '14_next_steps': next_steps or [],
        '15_acceptance': acceptance or [],
        '16_budget': budget or {},
        '17_feature_refs': feature_refs or [],
        '18_memory_refs': memory_refs or [],
        'auth_note': '接管不得扩大原任务授权；密钥不得写入交接包',
    }
    path = HANDOFF / f'{hid}.json'
    _write(path, pack)
    try:
        from aos_nexus_state import emit
        emit('handoff.requested', project_id=project_id, task_id=task_id,
             agent=from_agent, payload={'to': to_agent, 'id': hid})
        from aos_nexus_bus import send
        send(from_agent, to_agent, 'handoff.request',
             f'Handoff {hid}: {goal[:200]}',
             project_id=project_id, task_id=task_id,
             files=[str(path)], priority='high', dedupe_key=f'handoff:{hid}')
    except Exception:
        pass
    return {'ok': True, 'pack': pack, 'path': str(path)}


def accept(handoff_id: str, *, by_agent: str, note: str = '') -> dict:
    path = HANDOFF / f'{handoff_id}.json'
    if not path.is_file():
        # try prefix
        matches = list(HANDOFF.glob(f'{handoff_id}*.json'))
        if not matches:
            return {'ok': False, 'error': 'not_found'}
        path = matches[0]
    pack = json.loads(path.read_text(encoding='utf-8'))
    if pack.get('to') != by_agent.lower():
        return {'ok': False, 'error': 'wrong_receiver', 'expected': pack.get('to')}
    if pack.get('status') == 'accepted':
        return {'ok': True, 'already': True, 'pack': pack}
    pack['status'] = 'accepted'
    pack['accepted_at'] = now()
    pack['accept_note'] = note
    _write(path, pack)
    try:
        from aos_nexus_state import emit
        emit('handoff.accepted', project_id=pack.get('project_id'),
             task_id=pack.get('task_id'), agent=by_agent,
             payload={'id': pack['id'], 'from': pack['from']})
        from aos_nexus_bus import send
        send(by_agent, pack['from'], 'handoff.accept',
             f'Accepted handoff {pack["id"]}',
             project_id=pack.get('project_id'), task_id=pack.get('task_id'),
             priority='high')
    except Exception:
        pass
    return {'ok': True, 'pack': pack}


def get(handoff_id: str) -> dict:
    path = HANDOFF / f'{handoff_id}.json'
    if not path.is_file():
        matches = list(HANDOFF.glob(f'{handoff_id}*.json'))
        if not matches:
            return {'ok': False, 'error': 'not_found'}
        path = matches[0]
    return {'ok': True, 'pack': json.loads(path.read_text(encoding='utf-8'))}


def list_pending(*, to_agent: str | None = None, limit: int = 20) -> dict:
    rows = []
    if HANDOFF.is_dir():
        for p in sorted(HANDOFF.glob('*.json'), key=lambda x: x.stat().st_mtime, reverse=True):
            try:
                pack = json.loads(p.read_text(encoding='utf-8'))
            except (OSError, ValueError):
                continue
            if pack.get('status') != 'pending':
                continue
            if to_agent and pack.get('to') != to_agent.lower():
                continue
            rows.append(pack)
            if len(rows) >= limit:
                break
    return {'ok': True, 'n': len(rows), 'handoffs': rows}


def inline_keyboard(packs: list | None = None, *, limit: int = 3) -> dict | None:
    """Telegram 可点选：详情 / 接受 / 忽略。callback 前缀 ho:"""
    packs = packs if packs is not None else (list_pending(limit=limit).get('handoffs') or [])
    if not packs:
        return None
    rows = []
    for h in packs[:limit]:
        hid = (h.get('id') or '')[:16]
        if not hid:
            continue
        label = f"{h.get('from')}→{h.get('to')}"
        rows.append([
            {'text': f'详情 {hid[:8]}', 'callback_data': f'ho:detail:{hid}'},
            {'text': f'接受({label})', 'callback_data': f'ho:accept:{hid}'},
            {'text': '忽略', 'callback_data': f'ho:dismiss:{hid}'},
        ])
    rows.append([{'text': '待交接列表', 'callback_data': 'ho:list:'}])
    return {'inline_keyboard': rows}


def dismiss(handoff_id: str, *, by: str = 'telegram') -> dict:
    g = get(handoff_id)
    if not g.get('ok'):
        return g
    pack = g['pack']
    if pack.get('status') not in ('pending',):
        return {'ok': True, 'already': True, 'pack': pack}
    pack['status'] = 'dismissed'
    pack['dismissed_at'] = now()
    pack['dismissed_by'] = by
    path = HANDOFF / f"{pack['id']}.json"
    _write(path, pack)
    return {'ok': True, 'pack': pack}


def handle_callback(data: str, *, actor: str = 'telegram') -> dict:
    """ho:list: | ho:detail:<id> | ho:accept:<id> | ho:dismiss:<id>"""
    raw = (data or '').strip()
    if not raw.startswith('ho:'):
        return {'ok': False, 'error': 'not_handoff_callback'}
    parts = raw.split(':', 2)
    action = parts[1] if len(parts) > 1 else ''
    hid = parts[2] if len(parts) > 2 else ''
    if action == 'list':
        pending = list_pending(limit=5)
        lines = [f"待交接 {pending.get('n') or 0} 项："]
        for h in pending.get('handoffs') or []:
            lines.append(
                f"· {h.get('id')} {h.get('from')}→{h.get('to')}: "
                f"{(h.get('2_goal') or h.get('goal') or '')[:48]}"
            )
        if not (pending.get('handoffs') or []):
            lines.append('（当前为空）')
        return {
            'ok': True, 'reply': '\n'.join(lines),
            'markup': inline_keyboard(pending.get('handoffs') or []),
        }
    if action == 'detail':
        g = get(hid)
        if not g.get('ok'):
            return {'ok': False, 'reply': f'未找到交接包 {hid}', 'error': 'not_found'}
        pack = g['pack']
        reply = (
            f"交接包 {pack.get('id')}\n"
            f"{pack.get('from')} → {pack.get('to')} · 状态 {pack.get('status')}\n"
            f"目标：{(pack.get('2_goal') or pack.get('goal') or '')[:200]}\n"
            f"剩余：{', '.join((pack.get('5_remaining') or pack.get('remaining') or [])[:4])}\n"
            f"约束：{', '.join((pack.get('user_constraints') or [])[:3])}"
        )
        return {
            'ok': True, 'reply': reply, 'pack': pack,
            'markup': inline_keyboard([pack]),
        }
    if action == 'accept':
        g = get(hid)
        if not g.get('ok'):
            return {'ok': False, 'reply': f'未找到交接包 {hid}', 'error': 'not_found'}
        to_a = (g['pack'].get('to') or 'codex')
        r = accept(hid, by_agent=to_a, note=f'accepted_via:{actor}')
        if not r.get('ok'):
            return {
                'ok': False,
                'reply': f"接受失败：{r.get('error')}（期望接收方 {r.get('expected')}）",
                'error': r.get('error'),
            }
        try:
            from aos_experience import record_event
            record_event(
                kind='handoff_accept', ok=True,
                summary=f"handoff {hid} accepted by {to_a}",
                meta={'handoff_id': hid, 'to': to_a},
            )
        except Exception:
            pass
        return {
            'ok': True,
            'reply': (
                f"已接受交接 {r['pack'].get('id')}\n"
                f"{r['pack'].get('from')} → {r['pack'].get('to')}\n"
                f"接管方应先读包再改代码；不会自动扩大授权。"
            ),
            'result': r,
            'markup': inline_keyboard(),
        }
    if action == 'dismiss':
        r = dismiss(hid, by=actor)
        return {
            'ok': r.get('ok', False),
            'reply': f"已忽略交接 {hid}" if r.get('ok') else f"忽略失败：{r.get('error')}",
            'result': r,
            'markup': inline_keyboard(),
        }
    return {'ok': False, 'error': 'unknown_handoff_action', 'reply': '未知交接按钮'}
