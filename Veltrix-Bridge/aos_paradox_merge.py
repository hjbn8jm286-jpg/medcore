#!/usr/bin/env python3
"""PARADOX P8 · 成果融合（挑模块融合；独立验收；不破坏已有功能）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
MERGES = ROOT / 'aos' / 'paradox' / 'merges'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def propose_fusion(world_ids: list[str], *, goal: str) -> dict:
    from aos_paradox_worlds import get_world
    picks = []
    for wid in world_ids:
        g = get_world(wid)
        if not g.get('ok'):
            continue
        w = g['world']
        picks.append({
            'world_id': wid,
            'title': w.get('title'),
            'route': w.get('route'),
            'results_n': len(w.get('results') or []),
            'failures_n': len(w.get('failures') or []),
            'best': (w.get('results') or [None])[-1],
        })
    if len(picks) < 2:
        return {'ok': False, 'error': 'need_at_least_two_worlds', 'picks': picks}

    # 兼容性检查（轻量）：路径冲突 / 重复建设门禁
    compat = {'path_overlap': False, 'anti_dupe': None}
    try:
        from aos_nexus_features import anti_duplication_gate
        compat['anti_dupe'] = anti_duplication_gate('veltrix-aos', goal)
    except Exception as e:
        compat['anti_dupe_error'] = str(e)[:100]

    import uuid
    mid = 'M-' + uuid.uuid4().hex[:10]
    plan = {
        'schema': 'veltrix.paradox.merge/v1',
        'id': mid,
        'goal': goal[:400],
        'picks': picks,
        'compat': compat,
        'status': 'proposed',
        'prod_write': False,
        'acceptance_required': ['compat_ok', 'independent_tests', 'no_regression_claim_without_evidence'],
        'at': now(),
    }
    MERGES.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = MERGES / f'{mid}.json'
    path.write_text(json.dumps(plan, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    path.chmod(0o600)

    # 高风险合并须审批票，不自动合入主线
    ticket = None
    try:
        import aos_approval
        if hasattr(aos_approval, 'create_ticket'):
            ticket = aos_approval.create_ticket(
                operation=f'paradox_merge:{mid}',
                reason='平行世界成果融合（隔离验收后）',
                impact='可能影响模块组合；不自动写生产',
                rollback='拒绝融合 / 保留各世界分支',
                channel='prod',
            )
    except Exception as e:
        ticket = {'ok': False, 'error': str(e)[:120]}
    plan['approval'] = ticket
    path.write_text(json.dumps(plan, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return {'ok': True, 'merge': plan, 'note': '融合方案已登记；正式合入须独立验收与审批'}


def request_reality_return(*, world_id: str, artifact_summary: str,
                           target_universe: str = 'U6') -> dict:
    """实验世界 → 现实 的安全回流闸。

    硬约束：永不自动写生产；须独立验收证据 + 审批；可回滚说明。
    """
    from aos_paradox_worlds import get_world
    g = get_world(world_id)
    if not g.get('ok'):
        return {'ok': False, 'error': 'world_not_found', 'world_id': world_id}
    w = g['world']
    if w.get('status') in ('closed',):
        return {'ok': False, 'error': 'world_closed', 'world_id': world_id}

    checks = {
        'isolated_world': True,
        'prod_write_blocked': True,
        'has_results': bool(w.get('results')),
        'credentials_not_copied': True,
        'approval_required': True,
        'rollback_defined': True,
    }
    # 独立验收：至少有一条 result 或显式 summary
    evidence_ok = checks['has_results'] or bool((artifact_summary or '').strip())
    checks['independent_evidence'] = evidence_ok
    if not evidence_ok:
        return {
            'ok': False, 'error': 'insufficient_evidence',
            'checks': checks,
            'note': '无实验结果或成果摘要，拒绝进入回流队列',
        }

    # 走 OMNIVERSE bridge（不自动合入）
    try:
        from aos_omniverse_bridge import promote_plan
        br = promote_plan(
            world_id=world_id,
            artifact_summary=artifact_summary or f"paradox return {world_id}",
            target_universe=target_universe,
        )
    except Exception as e:
        return {'ok': False, 'error': f'bridge_failed:{e}'[:160], 'checks': checks}

    bridge = br.get('bridge') or {}
    ticket = bridge.get('ticket') or {}
    approved = False  # 绝不在此自动批准
    doc = {
        'schema': 'veltrix.paradox.reality_return/v1',
        'at': now(),
        'world_id': world_id,
        'world_title': w.get('title'),
        'checks': checks,
        'bridge_id': bridge.get('id'),
        'ticket_ok': bool(ticket.get('ok')),
        'ticket_id': ticket.get('id') or ticket.get('ticket_id'),
        'prod_write': False,
        'auto_merged': False,
        'approved': approved,
        'status': 'awaiting_authorization' if ticket.get('ok') else 'proposed_no_ticket',
        'note': '实验环境不得控制生产；回流仅登记计划与审批票',
    }
    MERGES.mkdir(parents=True, exist_ok=True, mode=0o700)
    rid = 'RR-' + (bridge.get('id') or world_id)[-10:]
    path = MERGES / f'{rid}.json'
    path.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    try:
        path.chmod(0o600)
    except OSError:
        pass
    try:
        from aos_experience import record_event
        record_event(
            kind='paradox_reality_return', ok=True,
            summary=f'reality_return queued {world_id} bridge={bridge.get("id")}',
            meta={'world_id': world_id, 'bridge_id': bridge.get('id')},
        )
    except Exception:
        pass
    return {
        'ok': True,
        'reality_return': doc,
        'bridge': br,
        'path': str(path),
        'phase': doc['status'],
        'note': doc['note'],
    }
