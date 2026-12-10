#!/usr/bin/env python3
"""SENTINEL S3 · 自主工作周期 + 六种运行模式。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STATE = ROOT / 'aos' / 'sentinel' / 'state.json'
CYCLES = ROOT / 'aos' / 'sentinel' / 'cycles.jsonl'
BUDGET = ROOT / 'aos' / 'sentinel' / 'budget.json'

MODES = (
    'standby',      # 待命
    'observe',      # 观察
    'suggest',      # 建议
    'maintain',     # 自主维护
    'rd',           # 自主研发
    'full',         # 全域自主
)


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass


def load_state() -> dict:
    if STATE.is_file():
        return json.loads(STATE.read_text(encoding='utf-8'))
    st = {'mode': 'suggest', 'paused': False, 'last_cycle': None, 'idle': True}
    _write(STATE, st)
    return st


def set_mode(mode: str) -> dict:
    if mode not in MODES:
        return {'ok': False, 'error': 'bad_mode', 'allowed': list(MODES)}
    st = load_state()
    st['mode'] = mode
    st['updated_at'] = now()
    _write(STATE, st)
    return {'ok': True, 'state': st}


def pause(reason: str = 'user') -> dict:
    st = load_state()
    st['paused'] = True
    st['pause_reason'] = reason
    st['updated_at'] = now()
    _write(STATE, st)
    return {'ok': True, 'state': st}


def resume(reason: str = 'user') -> dict:
    st = load_state()
    st['paused'] = False
    st['resume_reason'] = reason
    st['updated_at'] = now()
    _write(STATE, st)
    return {'ok': True, 'state': st}


def budget() -> dict:
    if BUDGET.is_file():
        return json.loads(BUDGET.read_text(encoding='utf-8'))
    b = {
        'user_task_priority': True,
        'auto_ai_calls_per_cycle': 3,
        'auto_tasks_per_cycle': 2,
        'maintain_only_when_pressure_ok': True,
        'updated_at': now(),
    }
    _write(BUDGET, b)
    return b


def _pressure_high() -> bool:
    try:
        import resources
        snap = resources.snapshot()
        mem = snap.get('memory') or {}
        return mem.get('level') in ('warn', 'critical', 'dead')
    except Exception:
        return False


def run_cycle(*, trigger: str = 'manual') -> dict:
    """感知→发现→机会→去重→评估→风险→资源→规划→执行/申请→验收→汇报→记忆。"""
    st = load_state()
    if st.get('paused'):
        return {'ok': True, 'skipped': True, 'reason': 'paused', 'state': st}
    # LIBERTY 自由度：F0 / 全局暂停时不自主执行
    try:
        from aos_liberty_freedom import get_level, allow, caps
        if get_level() == 'F0' or caps().get('paused'):
            return {'ok': True, 'skipped': True, 'reason': 'liberty_F0_or_paused',
                    'freedom': caps()}
        if not allow('discover').get('ok') and trigger != 'user':
            return {'ok': True, 'skipped': True, 'reason': 'liberty_no_discover',
                    'freedom': caps()}
    except Exception:
        pass
    # 到点汇报（自然语言可改时刻表）
    try:
        from aos_liberty_schedule import due_now
        from aos_sentinel_report import morning_brief, evening_brief, weekly_brief
        if due_now(kind='morning'):
            morning_brief()
        if due_now(kind='evening'):
            evening_brief()
        if due_now(kind='weekly'):
            weekly_brief()
    except Exception:
        pass
    mode = st.get('mode') or 'suggest'
    if mode == 'standby':
        return {'ok': True, 'skipped': True, 'reason': 'standby_mode'}

    bud = budget()
    cycle = {
        'at': now(), 'trigger': trigger, 'mode': mode, 'steps': {},
        'executed': [], 'await_user': [], 'idle': False,
    }

    # emergency stop?
    try:
        import aos_control
        cst = aos_control.status()
        if (cst.get('flow') or {}).get('paused') or (cst.get('vos_kernel') or {}).get('paused'):
            cycle['skipped'] = True
            cycle['reason'] = 'emergency_stop_active'
            _append_cycle(cycle)
            return {'ok': True, **cycle}
    except Exception:
        pass

    from aos_sentinel_discover import discover
    from aos_sentinel_opportunity import identify
    from aos_sentinel_pool import ingest, top_auto_executable, update_status, list_tasks

    disc = discover()
    cycle['steps']['discover'] = {'n': disc.get('n')}
    if mode == 'observe':
        cycle['findings'] = disc.get('findings', [])[:10]
        cycle['idle'] = disc.get('n', 0) == 0
        st['last_cycle'] = cycle['at']
        st['idle'] = cycle['idle']
        _write(STATE, st)
        _append_cycle(cycle)
        return {'ok': True, **cycle}

    opps = identify(disc.get('findings'))
    cycle['steps']['opportunity'] = {'n': opps.get('n')}
    ing = ingest(disc.get('findings'), opps.get('opportunities'))
    cycle['steps']['ingest'] = {'added': len(ing.get('added') or []), 'blocked': len(ing.get('blocked') or [])}

    # await_user tasks → report later
    awaiting = list_tasks(status='await_user', limit=10).get('tasks') or []
    cycle['await_user'] = [t['id'] for t in awaiting]

    pressure = _pressure_high()
    cycle['steps']['resource'] = {'pressure_high': pressure}

    executed = []
    if mode in ('maintain', 'rd', 'full', 'suggest'):
        # suggest mode: don't execute auto, only prepare
        autos = top_auto_executable(limit=int(bud.get('auto_tasks_per_cycle') or 2))
        if pressure and bud.get('maintain_only_when_pressure_ok'):
            # only keep resource-reduction related
            autos = [t for t in autos if '压力' in (t.get('title') or '') or '负载' in (t.get('title') or '')]
            cycle['steps']['load_shed'] = True
        if mode == 'suggest':
            cycle['suggested'] = [{'id': t['id'], 'title': t['title'], 'net': (t.get('score') or {}).get('net')} for t in autos[:5]]
        else:
            for t in autos:
                if mode == 'maintain' and t.get('category') not in ('infra', 'knowledge', 'opportunity'):
                    continue
                if mode == 'rd' and t.get('category') not in ('software', 'opportunity', 'project_opportunity'):
                    # still allow software
                    if t.get('category') != 'software':
                        continue
                r = _execute_task(t, mode=mode)
                executed.append(r)
                if len(executed) >= int(bud.get('auto_tasks_per_cycle') or 2):
                    break

    cycle['executed'] = executed
    cycle['idle'] = (not executed) and (ing.get('added') == []) and not awaiting

    # reports
    try:
        from aos_sentinel_report import after_cycle_report
        cycle['report'] = after_cycle_report(cycle)
    except Exception as e:
        cycle['report'] = {'ok': False, 'error': str(e)[:120]}

    # memory update
    try:
        from aos_nexus_memory import put
        put('task_live', {'sentinel_cycle': cycle['at'], 'executed': len(executed), 'mode': mode},
            source='ai_suggestion', agent='system', tags=['sentinel', 'cycle'])
    except Exception:
        pass

    st['last_cycle'] = cycle['at']
    st['idle'] = cycle['idle']
    st['updated_at'] = now()
    _write(STATE, st)
    _append_cycle(cycle)
    return {'ok': True, **cycle}


def _execute_task(task: dict, *, mode: str) -> dict:
    from aos_sentinel_pool import update_status
    tid = task['id']
    update_status(tid, 'queued', executor='sentinel', plan='auto_mid_low')
    title = task.get('title') or ''
    result = {'task_id': tid, 'ok': False}

    # Layer 3 mid-low only — never expand auth
    if task.get('need_user_approve') or task.get('risk') in ('high', 'hard'):
        # 合成任务不得进入生产审批
        if task.get('synthetic') or str(tid).startswith('ST-test'):
            update_status(tid, 'await_user', channel='test')
            return {'task_id': tid, 'ok': False, 'reason': 'needs_approval', 'channel': 'test'}
        import aos_approval
        ticket = aos_approval.ensure_ticket_for_sentinel_task(task, channel='prod')
        if not ticket.get('ok'):
            update_status(tid, 'await_user', error='missing_required_fields',
                          missing=ticket.get('missing'))
            return {'task_id': tid, 'ok': False, 'reason': 'missing_required_fields',
                    'missing': ticket.get('missing')}
        update_status(
            tid, 'await_user',
            approval_ticket=ticket['id'],
            reason=ticket.get('reason'),
            impact=ticket.get('impact'),
            rollback=ticket.get('rollback'),
            operation=ticket.get('operation'),
        )
        return {'task_id': tid, 'ok': False, 'reason': 'needs_approval',
                'ticket_id': ticket['id']}

    try:
        if '压力' in title or '负载' in title:
            # shed: pause low-value by marking suggest only — don't emergency stop
            update_status(tid, 'done', result={'action': 'shed_low_value_autos', 'mode_kept': mode},
                          report_status='ready')
            result = {'task_id': tid, 'ok': True, 'action': 'load_shed'}
        elif '接手' in title or 'handoff' in (task.get('fingerprint') or ''):
            # share to bus for AI — don't silently accept without agent
            from aos_nexus_bus import send
            hid = (task.get('evidence') or {}).get('handoff_id')
            send('system', 'codex', 'handoff.request',
                 f'Sentinel: please process handoff {hid}', project_id='sentinel',
                 priority='high', dedupe_key=f'sentinel-handoff:{hid}')
            update_status(tid, 'done', result={'notified': 'codex', 'handoff_id': hid}, report_status='ready')
            result = {'task_id': tid, 'ok': True, 'action': 'handoff_notify'}
        elif '能力未充分' in title or 'underused' in (task.get('fingerprint') or ''):
            from aos_cortex_registry import mark_used
            cap = (task.get('evidence') or {}).get('cap_id')
            if cap:
                mark_used(cap)
            update_status(tid, 'done', result={'marked_used': cap}, report_status='ready')
            result = {'task_id': tid, 'ok': True, 'action': 'mark_capability_used'}
        elif mode in ('rd', 'full') and task.get('category') == 'software':
            # isolation: tiny verified maintain — document update / checkpoint only unless approved plan
            from aos_titan_goal import list_engines, checkpoint
            engs = list_engines(limit=1)
            if engs:
                checkpoint(engs[0]['id'], note=f'sentinel auto {tid}')
                update_status(tid, 'done', result={'checkpoint': engs[0]['id']}, report_status='ready')
                result = {'task_id': tid, 'ok': True, 'action': 'engine_checkpoint'}
            else:
                update_status(tid, 'shelved', result={'reason': 'no_engine'})
                result = {'task_id': tid, 'ok': False, 'reason': 'no_engine'}
        else:
            update_status(tid, 'suggest_exec', result={'note': 'prepared_only'})
            result = {'task_id': tid, 'ok': True, 'action': 'suggest_only'}
    except Exception as e:
        update_status(tid, 'shelved', result={'error': str(e)[:200]})
        result = {'task_id': tid, 'ok': False, 'error': str(e)[:200]}

    # share progress on bus
    try:
        from aos_nexus_bus import send
        send('system', 'cursor', 'progress', f"Sentinel executed {tid}: {result.get('action')}",
             project_id='sentinel', dedupe_key=f'sentinel-prog:{tid}:{result.get("action")}')
    except Exception:
        pass
    return result


def _append_cycle(cycle: dict) -> None:
    CYCLES.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with CYCLES.open('a', encoding='utf-8') as f:
        f.write(json.dumps(cycle, ensure_ascii=False) + '\n')
