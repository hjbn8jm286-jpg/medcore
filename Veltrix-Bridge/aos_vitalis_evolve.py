#!/usr/bin/env python3
"""VITALIS V12 · 受控自主进化（包装 aos_evolve；禁止自降安全策略）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def run(*, promote: bool = False) -> dict:
    try:
        from aos_liberty_freedom import allow
        if not allow('self_optimize').get('ok') and not allow('explore').get('ok'):
            return {'ok': False, 'error': 'freedom_denied', 'at': now()}
    except Exception:
        pass
    try:
        from aos_vitalis_qi import allocate
        if not allocate().get('allow'):
            return {'ok': False, 'error': 'qi_gate', 'at': now()}
    except Exception:
        pass
    out = {'at': now(), 'promote_requested': promote, 'safety_lowered': False}
    try:
        import aos_evolve
        # 验收/默认：只跑缺口发现，避免完整 evolve 周期过久
        gaps = aos_evolve.discover_gaps() if hasattr(aos_evolve, 'discover_gaps') else []
        out['gaps_n'] = len(gaps) if isinstance(gaps, list) else None
        out['ok'] = True
        out['note'] = '未自动 promote；完整 run_cycle 可显式调用'
        if promote:
            out['promote'] = {
                'ok': False,
                'deferred': True,
                'note': '自我修改须隔离测试+独立审查+回归+可回滚；请用 aos_evolve.approve_promote 显式批准',
            }
    except Exception as e:
        out['ok'] = False
        out['error'] = str(e)[:200]
    return out


def rollback(proposal_id: str, note: str = '') -> dict:
    try:
        import aos_evolve
        return {'ok': True, 'result': aos_evolve.rollback(proposal_id, note=note or 'vitalis'), 'at': now()}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200]}
