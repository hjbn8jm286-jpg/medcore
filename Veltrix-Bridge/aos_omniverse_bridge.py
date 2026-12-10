#!/usr/bin/env python3
"""OMNIVERSE O12 · Universe Bridge：现实↔平行（实验世界不得自获生产权限）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
FLOW = ROOT / 'aos' / 'omniverse' / 'bridges'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def promote_plan(*, world_id: str, artifact_summary: str, target_universe: str = 'U6') -> dict:
    """登记回归现实计划；不自动写生产。"""
    import uuid
    bid = 'B-' + uuid.uuid4().hex[:10]
    plan = {
        'schema': 'veltrix.omniverse.bridge/v1',
        'id': bid,
        'world_id': world_id,
        'target_universe': target_universe,
        'artifact_summary': artifact_summary[:800],
        'steps': [
            'reality_problem', 'experiment_world', 'multi_route', 'independent_accept',
            'select', 'permission_check', 'reality_apply', 'observe', 'experience',
        ],
        'prod_write': False,
        'credentials_copied': False,
        'status': 'proposed',
        'gate': 'existing_release_and_approval',
        'at': now(),
    }
    # 防重复 / 审批
    try:
        from aos_nexus_features import anti_duplication_gate
        plan['dupe_gate'] = anti_duplication_gate('veltrix-aos', artifact_summary)
    except Exception as e:
        plan['dupe_gate'] = {'error': str(e)[:80]}
    try:
        import aos_approval
        plan['ticket'] = aos_approval.create_ticket(
            kind='omniverse_bridge',
            subject_id=bid,
            title='平行世界成果回归现实',
            operation=f'bridge_promote:{world_id}',
            reason=artifact_summary[:400],
            impact='可能影响授权项目代码；不自动合并',
            risk='high',
            rollback='拒绝票 / 保留实验世界',
            channel='prod',
        )
    except Exception as e:
        plan['ticket'] = {'ok': False, 'error': str(e)[:120]}
    FLOW.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = FLOW / f'{bid}.json'
    path.write_text(json.dumps(plan, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    path.chmod(0o600)
    return {'ok': True, 'bridge': plan, 'path': str(path),
            'note': '实验世界未获得生产权限；须审批与发布门禁'}
