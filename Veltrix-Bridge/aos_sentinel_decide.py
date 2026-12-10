#!/usr/bin/env python3
"""SENTINEL · Telegram 交互式决策（自由语言 + 票号按钮，高风险走统一审批票）。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
PENDING = ROOT / 'aos' / 'sentinel' / 'decision_context.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)


def set_context(task_ids: list) -> dict:
    ctx = {'task_ids': task_ids[:5], 'at': now()}
    _write(PENDING, ctx)
    return ctx


def load_context() -> dict:
    if PENDING.is_file():
        return json.loads(PENDING.read_text(encoding='utf-8'))
    return {'task_ids': []}


def handle_reply(text: str) -> dict | None:
    """若匹配决策/审批回复则处理并返回结果；否则 None。

    自由语言优先走 aos_approval.handle_nl（批准/拒绝/暂缓/详情/待办）。
    高风险不得用「普通批准」绕过单次票。
    """
    t = (text or '').strip()
    if not t:
        return None

    # 1) 统一审批票自由语言（含「有哪些待审批」「批准」「拒绝这个」等）
    try:
        import aos_approval
        nl = aos_approval.handle_nl(t, actor='sentinel_nl', channel='prod')
        if nl is not None:
            return {
                'ok': nl.get('ok', False),
                'reply': nl.get('reply') or nl.get('text') or nl.get('error'),
                'error': nl.get('error'),
                'ticket_id': nl.get('ticket_id'),
                'decision': nl.get('decision'),
            }
    except Exception:
        pass

    from aos_sentinel_pool import list_tasks, update_status, load

    m2 = re.search(r'(批准|同意|执行)\s*(ST-[a-f0-9]+|AP-[a-f0-9]+|[a-f0-9]{8,16})?', t, re.I)
    m3 = re.search(r'(拒绝|不要|不需要)\s*(ST-[a-f0-9]+|AP-[a-f0-9]+|[a-f0-9]{8,16})?', t, re.I)
    m4 = re.search(r'(暂缓|下周|先放着)\s*(ST-[a-f0-9]+|AP-[a-f0-9]+|[a-f0-9]{8,16})?', t, re.I)

    def _resolve(tid_part: str | None):
        pool = load()
        if tid_part:
            if tid_part.startswith('ST-') and tid_part in pool['tasks']:
                return tid_part
            if tid_part.upper().startswith('AP-') or tid_part.startswith('AP-'):
                return tid_part  # ticket id — caller handles
            for tid, task in pool['tasks'].items():
                if tid.startswith(tid_part) or tid.endswith(tid_part) or tid[3:].startswith(tid_part):
                    return tid
        ctx = load_context().get('task_ids') or []
        await_u = [x['id'] for x in list_tasks(status='await_user', limit=5).get('tasks') or []]
        candidates = [c for c in (ctx or await_u) if not str(c).startswith('ST-test')]
        if len(candidates) == 1:
            return candidates[0]
        if len(candidates) > 1 and not tid_part:
            return None
        return candidates[0] if candidates else None

    if m2:
        tid = _resolve(m2.group(2))
        if not tid:
            return {'ok': False, 'error': 'ambiguous_or_missing_task',
                    'reply': '有多个待办。请点审批消息按钮，或说「批准 AP-xxxx」/「有哪些待审批」。'}
        # AP- ticket path
        if str(tid).upper().startswith('AP-') or str(tid).startswith('AP-'):
            import aos_approval
            r = aos_approval.approve(tid, actor='sentinel_nl', note=t[:120])
            return {'ok': r.get('ok'), 'reply': r.get('reply') or (
                f'已批准 {tid}' if r.get('ok') else (r.get('error') or '失败'))}
        task = load()['tasks'].get(tid)
        if task and task.get('risk') in ('high', 'hard'):
            # 必须出正式票，禁止无票「普通批准」
            import aos_approval
            ticket = aos_approval.ensure_ticket_for_sentinel_task(task, channel='prod')
            if not ticket.get('ok'):
                return {'ok': False, 'reply': (
                    f'高风险任务 {tid} 无法出票：缺少 {ticket.get("missing")}。'
                    '缺少必要信息的高风险任务不得执行。')}
            from aos_sentinel_pool import update_status as _us
            _us(tid, 'await_user', approval_ticket=ticket['id'],
                reason=ticket.get('reason'), impact=ticket.get('impact'),
                rollback=ticket.get('rollback'), operation=ticket.get('operation'))
            from aos_sentinel_report import decision_request
            decision_request({**task, **{k: ticket.get(k) for k in (
                'reason', 'impact', 'rollback', 'operation', 'approval_ticket')},
                'approval_ticket': ticket['id'], 'id': tid})
            return {
                'ok': False,
                'reply': (
                    f'任务 {tid} 为高风险，已生成单次审批票 {ticket["id"]}。\n'
                    '请点审批消息上的「批准」按钮，或直接回复「批准」（仅一条待办时可省略票号）。\n'
                    '普通口头批准不会绕过 HARD_RISK/高风险单次票。'
                ),
                'ticket_id': ticket['id'],
            }
        update_status(tid, 'auto_approved', user_feedback='approved_via_telegram')
        from aos_sentinel_cycle import run_cycle
        run_cycle(trigger='user_approve')
        return {'ok': True, 'reply': f'已批准并尝试执行 {tid}（未扩大永久权限）'}

    if m3 or re.search(r'这个方向不需要继续|以后不要', t):
        tid = _resolve(m3.group(2) if m3 else None)
        if not tid:
            return {'ok': False, 'reply': '请指定：拒绝 AP-xxxx / 拒绝 ST-xxxx，或先「有哪些待审批」'}
        if str(tid).upper().startswith('AP-') or str(tid).startswith('AP-'):
            import aos_approval
            r = aos_approval.reject(tid, actor='sentinel_nl', note=t[:120])
            return {'ok': r.get('ok'), 'reply': r.get('reply') or (
                f'已拒绝 {tid}' if r.get('ok') else (r.get('error') or '失败'))}
        update_status(tid, 'rejected', user_feedback=t[:200])
        return {'ok': True, 'reply': f'已拒绝 {tid}，无新证据前不会反复提出'}

    if m4 or '放到下周' in t or t in ('先暂停', '暂缓'):
        tid = _resolve(m4.group(2) if m4 else None)
        if not tid and t in ('先暂停',):
            from aos_sentinel_cycle import pause
            pause('user_telegram')
            return {'ok': True, 'reply': '已暂停全部 SENTINEL 自主工作。恢复请说「恢复自主」或 /sentinel resume'}
        if not tid:
            return {'ok': False, 'reply': '请指定：暂缓 AP-xxxx，或先查看待审批'}
        if str(tid).upper().startswith('AP-') or str(tid).startswith('AP-'):
            import aos_approval
            r = aos_approval.defer(tid, actor='sentinel_nl', note=t[:120])
            return {'ok': r.get('ok'), 'reply': r.get('reply') or (
                f'已暂缓 {tid}' if r.get('ok') else (r.get('error') or '失败'))}
        update_status(tid, 'shelved', user_feedback=t[:200])
        return {'ok': True, 'reply': f'已暂缓 {tid}'}

    if re.search(r'让\s*codex\s*处理', t, re.I):
        tid = _resolve(None)
        if not tid:
            return {'ok': False, 'reply': '请指定任务ID'}
        from aos_nexus_bus import send
        send('system', 'codex', 'task', f'Sentinel user assigned task {tid}', project_id='sentinel',
             priority='high', dedupe_key=f'assign-codex:{tid}')
        update_status(tid, 'queued', executor='codex')
        return {'ok': True, 'reply': f'已请 Codex 处理 {tid}'}

    if re.search(r'让三个\s*ai\s*联合', t, re.I):
        from aos_titan_team import form_team
        form_team('sentinel-joint', phase='siege')
        return {'ok': True, 'reply': '已组建三 AI 联合分析团队（siege）'}

    if '为什么值得做' in t or re.search(r'查看详情|看详情', t):
        tid = _resolve(None)
        if not tid:
            return {'ok': False, 'reply': '请指定任务ID或先「有哪些待审批」'}
        if str(tid).startswith('AP-'):
            import aos_approval
            d = aos_approval.detail(tid)
            return {'ok': d.get('ok'), 'reply': d.get('text')}
        task = load()['tasks'].get(tid) or {}
        return {'ok': True, 'reply': (
            f"{tid}\n价值：{task.get('score')}\n原因：{task.get('why') or task.get('reason') or task.get('source')}\n"
            f"影响：{task.get('impact')}\n依据：{json.dumps(task.get('evidence'), ensure_ascii=False)[:500]}"
        )}

    if '以后类似任务自动处理' in t:
        pref_path = ROOT / 'aos' / 'sentinel' / 'user_prefs.json'
        pref = {}
        if pref_path.is_file():
            pref = json.loads(pref_path.read_text())
        pref['auto_similar_mid_low'] = True
        pref['at'] = now()
        _write(pref_path, pref)
        return {'ok': True, 'reply': '已记录：同类中低风险可自动处理（不含高风险/HARD_RISK）'}

    if t in ('恢复自主', '继续自主'):
        from aos_sentinel_cycle import resume
        resume('user_telegram')
        return {'ok': True, 'reply': '已恢复 SENTINEL 自主周期'}

    return None
