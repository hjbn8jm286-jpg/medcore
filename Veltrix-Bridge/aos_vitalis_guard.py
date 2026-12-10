#!/usr/bin/env python3
"""VITALIS V9 · 卫气：主动防御与可回滚恢复（复用 control/doctor/matrix/approval）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def sense(*, quick: bool = False) -> dict:
    out = {'schema': 'veltrix.vitalis.guard/v1', 'at': now(), 'alerts': []}
    try:
        import aos_control
        st = aos_control.status()
        out['control'] = {
            'flow_paused': (st.get('flow') or {}).get('paused'),
            'vos_paused': (st.get('vos_kernel') or {}).get('paused'),
        }
        if out['control'].get('flow_paused') or out['control'].get('vos_paused'):
            out['alerts'].append({'kind': 'emergency_stop_active', 'severity': 'info'})
    except Exception as e:
        out['alerts'].append({'kind': 'control_error', 'error': str(e)[:100]})
    # MATRIX 健康
    try:
        rep = json.loads((ROOT / 'aos' / 'receipts' / 'matrix' / 'MATRIX-REPORT.json').read_text())
        c = rep.get('counts') or {}
        out['matrix'] = {
            'pass_complete': c.get('pass_complete'),
            'fail': c.get('fail'),
            'paths_total': c.get('paths_total'),
        }
        if c.get('fail'):
            out['alerts'].append({'kind': 'matrix_fail', 'n': c.get('fail'), 'severity': 'high'})
        if c.get('pass_complete') != 110:
            out['alerts'].append({'kind': 'matrix_not_full', 'pass': c.get('pass_complete'), 'severity': 'med'})
    except Exception as e:
        out['alerts'].append({'kind': 'matrix_unread', 'error': str(e)[:80]})
    if not quick:
        try:
            import aos_doctor
            # doctor.main 会打印；此处仅探测模块可导入
            out['doctor'] = {'module': 'aos_doctor', 'callable_main': hasattr(aos_doctor, 'main')}
        except Exception as e:
            out['doctor_error'] = str(e)[:120]
    try:
        import aos_approval
        n = aos_approval.list_pending(channel='prod', limit=20).get('n') or 0
        if n:
            out['alerts'].append({'kind': 'pending_approvals', 'n': n, 'severity': 'med'})
    except Exception:
        pass
    out['ok'] = True
    out['policy'] = {'never_disable_safety_to_fix': True, 'hard_risk_intact': True}
    return out


def heal_safe() -> dict:
    """仅可回滚的隔离/降级/释放，不关闭安全机制。"""
    actions = []
    try:
        from aos_vitalis_qi import release
        actions.append({'release': release()})
    except Exception as e:
        actions.append({'release_error': str(e)[:80]})
    try:
        from aos_vitalis_kidney import protect
        actions.append({'protect': protect()})
    except Exception as e:
        actions.append({'protect_error': str(e)[:80]})
    return {'ok': True, 'actions': actions, 'note': '未关闭任何安全策略', 'at': now()}


def summary_zh() -> str:
    s = sense(quick=True)
    m = s.get('matrix') or {}
    lines = [
        '【卫】防御与自愈',
        f"· 经络：{m.get('pass_complete')}/{m.get('paths_total')}（fail={m.get('fail')}）",
        f"· 告警：{len(s.get('alerts') or [])} 项",
    ]
    for a in (s.get('alerts') or [])[:5]:
        lines.append(f"  · {a.get('kind')}")
    lines.append('· 禁止以关闭安全机制换取「修好」')
    return '\n'.join(lines)
