#!/usr/bin/env python3
"""VITALIS V6 · 肝：任务阻塞疏导与全局协调（复用 handoff/pool/anti-dupe）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def diagnose() -> dict:
    issues = []
    try:
        from aos_nexus_bus import offline_pending
        for a in ('cursor', 'codex', 'deepseek'):
            n = offline_pending(a).get('pending', 0)
            if n == 0:
                issues.append({'kind': 'ai_idle', 'agent': a, 'severity': 'low'})
            elif n > 20:
                issues.append({'kind': 'ai_backlog', 'agent': a, 'n': n, 'severity': 'med'})
    except Exception as e:
        issues.append({'kind': 'bus_error', 'error': str(e)[:100]})
    try:
        from aos_sentinel_pool import list_tasks
        await_u = list_tasks(status='await_user', limit=20).get('tasks') or []
        if await_u:
            issues.append({'kind': 'approval_backlog', 'n': len(await_u), 'severity': 'med'})
        open_t = list_tasks(limit=30).get('tasks') or []
        stale = [t for t in open_t if (t.get('status') or '') in ('queued', 'running', 'blocked')]
        if len(stale) > 8:
            issues.append({'kind': 'task_pileup', 'n': len(stale), 'severity': 'med'})
    except Exception as e:
        issues.append({'kind': 'pool_error', 'error': str(e)[:100]})
    try:
        from aos_nexus_handoff import list_pending
        hp = list_pending(limit=10).get('handoffs') or []
        if hp:
            issues.append({'kind': 'pending_handoff', 'n': len(hp), 'severity': 'low'})
    except Exception:
        pass
    try:
        from aos_vitalis_qi import snapshot as qi
        p = (qi().get('pressure') or {}).get('level')
        if p in ('warn', 'critical'):
            issues.append({'kind': 'resource_pressure', 'level': p, 'severity': 'high' if p == 'critical' else 'med'})
    except Exception:
        pass
    return {'ok': True, 'issues': issues, 'n': len(issues), 'at': now()}


def drain(*, dry_run: bool = False) -> dict:
    """自主疏导：中低风险可调整；重大目标只提建议。"""
    diag = diagnose()
    actions = []
    for iss in diag.get('issues') or []:
        kind = iss.get('kind')
        if kind == 'ai_idle' and not dry_run:
            # 空闲仅记录建议，不在疏导路径同步跑重型 discover（由 heart/SENTINEL 周期承担）
            actions.append({'action': 'suggest_discover', 'agent': iss.get('agent'),
                            'note': '智能体空闲，可在下一心跳或用户指令时发现任务'})
        elif kind == 'pending_handoff':
            actions.append({'action': 'suggest_accept_handoff', 'note': '有待接受交接，可说「让 Codex 接手」'})
        elif kind == 'approval_backlog':
            actions.append({'action': 'notify_user_approvals', 'n': iss.get('n')})
        elif kind == 'resource_pressure':
            if not dry_run:
                try:
                    from aos_vitalis_qi import release
                    actions.append({'action': 'release_resources', 'result': release()})
                except Exception as e:
                    actions.append({'action': 'release_failed', 'error': str(e)[:80]})
        elif kind == 'task_pileup':
            actions.append({'action': 'suggest_reprioritize', 'note': '任务积压：建议降低低价值自主任务，不擅自改用户重大目标'})
    return {'ok': True, 'diagnose': diag, 'actions': actions, 'dry_run': dry_run, 'at': now()}


def summary_zh() -> str:
    d = diagnose()
    lines = ['【肝】阻塞与协调', f"· 检出问题：{d.get('n')} 项"]
    for iss in (d.get('issues') or [])[:6]:
        lines.append(f"· {iss.get('kind')}: { {k: v for k, v in iss.items() if k != 'kind'} }")
    if not d.get('issues'):
        lines.append('· 未发现明显阻塞（以实时状态为准）')
    return '\n'.join(lines)
