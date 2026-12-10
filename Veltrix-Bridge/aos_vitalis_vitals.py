#!/usr/bin/env python3
"""VITALIS V14 · 生命力指标（仅已定义可测量字段；未知标 unknown，禁虚构百分比）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def collect() -> dict:
    m = {
        'schema': 'veltrix.vitalis.vitals/v1',
        'at': now(),
        'metrics': {},
        'unknown': [],
        'forbidden': ['vitality_percent', 'iq_score', 'life_force_index'],
    }
    # 互联可用率
    try:
        rep = json.loads((ROOT / 'aos' / 'receipts' / 'matrix' / 'MATRIX-REPORT.json').read_text())
        c = rep.get('counts') or {}
        total = int(c.get('paths_total') or 0) or 110
        passed = int(c.get('pass_complete') or 0)
        m['metrics']['interconnect_availability'] = {
            'pass': passed, 'total': total, 'rate': round(passed / total, 4) if total else None,
        }
    except Exception:
        m['metrics']['interconnect_availability'] = 'unknown'
        m['unknown'].append('interconnect_availability')

    # 跨 AI 协作：以 bus 待读与 collab receipts 为代理
    try:
        from aos_nexus_bus import offline_pending
        m['metrics']['bus_pending'] = {
            a: offline_pending(a).get('pending', 0) for a in ('cursor', 'codex', 'deepseek')
        }
    except Exception:
        m['metrics']['bus_pending'] = 'unknown'
        m['unknown'].append('bus_pending')

    collab_dir = ROOT / 'aos' / 'receipts' / 'liberty'
    try:
        n = len(list(collab_dir.glob('collab-*.json'))) if collab_dir.is_dir() else 0
        m['metrics']['collab_receipts_n'] = n
    except Exception:
        m['metrics']['collab_receipts_n'] = 'unknown'

    # 功能资产 / 防重复
    try:
        from aos_nexus_features import load
        reg = load('veltrix-aos')
        m['metrics']['features_registered'] = len(reg.get('features') or {})
    except Exception:
        m['metrics']['features_registered'] = 'unknown'
        m['unknown'].append('features_registered')

    # 资源
    try:
        import resources
        p = resources.pressure(sample_pageouts=False)
        m['metrics']['host_pressure_level'] = p.get('level')
        m['metrics']['host_pressure_score'] = p.get('score')
    except Exception:
        m['unknown'].append('host_pressure')

    # 审批 / 安全
    try:
        import aos_approval
        m['metrics']['pending_approvals_prod'] = aos_approval.list_pending(channel='prod', limit=50).get('n') or 0
    except Exception:
        m['unknown'].append('pending_approvals')

    # 诚实未知（规范要求但系统尚未建计数器）
    for k in (
        'task_true_completion_rate', 'knowledge_reuse_rate', 'cross_ai_collab_success_rate',
        'duplicate_dev_rate', 'mttr_seconds', 'resource_efficiency', 'unit_cost_output',
        'autonomous_find_precision', 'skill_reuse_effect', 'user_intervention_count',
        'safety_violation_count',
    ):
        if k not in m['metrics']:
            m['metrics'][k] = 'unknown'
            m['unknown'].append(k)

    m['ok'] = True
    m['note'] = '仅输出已定义或明确 unknown 的指标；禁止生命力百分比'
    return m


def summary_zh() -> str:
    c = collect()
    ia = c['metrics'].get('interconnect_availability')
    lines = ['【生命力指标】（可测量 · 无虚构指数）']
    if isinstance(ia, dict):
        lines.append(f"· 互联可用：{ia.get('pass')}/{ia.get('total')}（rate={ia.get('rate')}）")
    lines.append(f"· 功能资产数：{c['metrics'].get('features_registered')}")
    lines.append(f"· 协作回执数：{c['metrics'].get('collab_receipts_n')}")
    lines.append(f"· 主机压力：{c['metrics'].get('host_pressure_level')}")
    lines.append(f"· 待审批：{c['metrics'].get('pending_approvals_prod')}")
    lines.append(f"· 尚未建计数器的指标：{len(c.get('unknown') or [])} 项 → unknown")
    return '\n'.join(lines)
