#!/usr/bin/env python3
"""G11 · 预算统一只读门面：槽位账本 ≠ 厂商额度。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def snapshot() -> dict:
    out = {
        'schema': 'veltrix.budget.facade/v1',
        'at': now(),
        'canonical_read': 'aos_budget_facade.snapshot',
        'distinction': {
            'slot_ledger': '并行 Goal / 项目槽位占用（project_budget_exhausted）',
            'provider_quota': '厂商 API 额度 / 计费（另查）',
            'note': '两者不能混为一谈',
        },
        'sources': {},
    }
    try:
        from aos_budget_director import snapshot as bd_snap, list_wait_queue
        out['sources']['budget_director'] = bd_snap()
        out['sources']['soft_fail_queue'] = list_wait_queue(limit=20)
    except Exception as e:
        out['sources']['budget_director'] = {'ok': False, 'error': str(e)[:160]}
    try:
        from aos_projects import list_projects, load_registry
        out['sources']['projects'] = {
            'n': len(list_projects()),
            'registry_keys': list((load_registry() or {}).keys())[:20],
        }
    except Exception as e:
        out['sources']['projects'] = {'ok': False, 'error': str(e)[:160]}
    try:
        from aos_goal import status as goal_status
        out['sources']['goals'] = goal_status()
    except Exception as e:
        out['sources']['goals'] = {'ok': False, 'error': str(e)[:160]}
    return out


def handle_nl(text: str) -> dict | None:
    import re
    t = (text or '').strip()
    if not re.search(r'(预算门面|统一预算|槽位.*额度|额度.*槽位|预算汇总)', t):
        return None
    snap = snapshot()
    lines = [
        '【预算统一门面 · 只读】',
        '槽位账本 ≠ 厂商 API 额度。',
        '',
    ]
    for k, v in (snap.get('sources') or {}).items():
        if isinstance(v, dict) and v.get('error'):
            lines.append(f"· {k}: 不可用")
        else:
            lines.append(f"· {k}: 可读")
    bd = (snap.get('sources') or {}).get('budget_director') or {}
    if isinstance(bd, dict):
        lines.append('')
        lines.append(f"预算导演摘要：{str(bd)[:400]}")
    return {'ok': True, 'intent': 'budget_facade', 'reply': '\n'.join(lines), 'result': snap}
