#!/usr/bin/env python3
"""VITALIS V1 · 气循环：算力/额度/节点负载动态视图（复用 resources/cost/profiles/circuit）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def snapshot() -> dict:
    out = {'schema': 'veltrix.vitalis.qi/v1', 'at': now()}
    try:
        import resources
        out['pressure'] = resources.pressure(sample_pageouts=False)
        out['gate'] = resources.gate()
        out['ai_usage'] = resources.ai_usage(limit=50)
    except Exception as e:
        out['resources_error'] = str(e)[:160]
    try:
        import aos_cost
        out['cost'] = aos_cost.snapshot()
        out['cost_gate'] = aos_cost.gate_ai_task()
    except Exception as e:
        out['cost_error'] = str(e)[:160]
    try:
        import aos_ai_profiles
        out['ai_profiles'] = aos_ai_profiles.profiles_snapshot()
    except Exception as e:
        out['ai_profiles_error'] = str(e)[:120]
    try:
        import aos_node_profiles
        out['nodes'] = aos_node_profiles.profiles_snapshot()
    except Exception as e:
        out['nodes_error'] = str(e)[:120]
    try:
        import aos_circuit
        out['circuit'] = aos_circuit.status()
    except Exception as e:
        out['circuit_error'] = str(e)[:120]
    try:
        from aos_nexus_bus import offline_pending
        out['ai_load'] = {a: offline_pending(a).get('pending', 0)
                          for a in ('cursor', 'codex', 'deepseek')}
    except Exception:
        out['ai_load'] = {}
    # 诚实未知字段
    out['unknown'] = {
        'gpu_meter': 'unknown',
        'token_exact': 'unknown',
        'money_usd': 'unknown',
        'note': 'aos_cost/resources 未提供精确 Token/$/GPU；不得虚构',
    }
    out['ok'] = 'resources_error' not in out
    return out


def allocate(*, task_value: float = 0.5, urgent: bool = False) -> dict:
    """根据门禁决定是否允许消耗气；不伪造任务。"""
    snap = snapshot()
    gate = snap.get('gate') or {}
    cost_gate = snap.get('cost_gate') or {}
    allow = bool(gate.get('allow_new_tasks', gate.get('ok', True)))
    if cost_gate.get('ok') is False:
        allow = False
    if (snap.get('pressure') or {}).get('level') == 'critical' and not urgent:
        allow = False
    return {
        'ok': allow,
        'allow': allow,
        'reason': None if allow else 'resource_or_budget_gate',
        'task_value': task_value,
        'urgent': urgent,
        'pressure_level': (snap.get('pressure') or {}).get('level'),
        'at': now(),
    }


def release() -> dict:
    try:
        import resources
        return {'ok': True, 'result': resources.release(), 'at': now()}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:160]}


def summary_zh(snap: dict | None = None) -> str:
    s = snap or snapshot()
    p = s.get('pressure') or {}
    g = s.get('gate') or {}
    load = s.get('ai_load') or {}
    lines = [
        '【气】执行资源',
        f"· 主机压力：{p.get('level') or '未知'}（score={p.get('score')}）",
        f"· 新任务门禁：{'允许' if g.get('allow_new_tasks', g.get('ok', True)) else '限制'}",
        f"· AI 待读：Cursor={load.get('cursor',0)} Codex={load.get('codex',0)} DeepSeek={load.get('deepseek',0)}",
    ]
    cg = s.get('cost_gate') or {}
    if cg:
        lines.append(f"· 额度门禁：{'通过' if cg.get('ok', True) else '拦截'} {cg.get('reason') or ''}".strip())
    lines.append('· Token/$/GPU：未计量（unknown，不虚构）')
    return '\n'.join(lines)
