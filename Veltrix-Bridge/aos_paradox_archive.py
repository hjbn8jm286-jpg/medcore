#!/usr/bin/env python3
"""PARADOX P7 · 失败世界档案馆。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
ARCHIVE = ROOT / 'aos' / 'paradox' / 'failures'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def archive_failure(*, hypothesis: str, method: str, reason: str,
                    excluded: list | None = None, reusable: list | None = None,
                    retry_when: list | None = None, world_id: str | None = None) -> dict:
    import uuid
    fid = 'F-' + uuid.uuid4().hex[:10]
    doc = {
        'schema': 'veltrix.paradox.failure/v1',
        'id': fid,
        'hypothesis': hypothesis[:800],
        'method': method[:800],
        'reason': reason[:800],
        'excluded_factors': excluded or [],
        'reusable': reusable or [],
        'retry_when': retry_when or ['dependency_change', 'model_capability_change', 'hardware_change'],
        'world_id': world_id,
        'at': now(),
    }
    ARCHIVE.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = ARCHIVE / f'{fid}.json'
    path.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    path.chmod(0o600)
    try:
        from aos_nexus_memory import put
        put('experience', {'paradox_failure': doc}, source='ai_suggestion', agent='paradox',
            tags=['paradox', 'failure'])
    except Exception:
        pass
    try:
        from aos_experience import fault_fingerprint
        doc['fingerprint'] = fault_fingerprint(reason) if callable(fault_fingerprint) else None
    except Exception:
        pass
    return {'ok': True, 'failure': doc, 'path': str(path)}


def reassess(failure_id: str, *, condition_met: str) -> dict:
    """条件变化时重新评估；禁止无条件重复失败实验。"""
    p = ARCHIVE / f'{failure_id}.json'
    if not p.is_file():
        return {'ok': False, 'error': 'not_found'}
    doc = json.loads(p.read_text(encoding='utf-8'))
    cond = (condition_met or '').strip()
    if not cond:
        return {'ok': False, 'error': 'no_condition', 'note': '禁止无条件重复失败实验'}
    allowed = doc.get('retry_when') or []
    if cond not in allowed and not any(c in cond for c in allowed):
        return {'ok': False, 'error': 'condition_not_listed', 'retry_when': allowed}
    from aos_paradox_counterfactual import propose
    r = propose(f"重试失败案 {failure_id}：{doc.get('hypothesis')}", topic=cond)
    return {'ok': True, 'reopened': r, 'failure_id': failure_id, 'condition': cond}


def list_failures(limit: int = 10) -> dict:
    if not ARCHIVE.is_dir():
        return {'ok': True, 'items': [], 'n': 0}
    items = []
    for p in sorted(ARCHIVE.glob('F-*.json'), key=lambda x: x.stat().st_mtime, reverse=True)[:limit]:
        try:
            items.append(json.loads(p.read_text(encoding='utf-8')))
        except Exception:
            pass
    return {'ok': True, 'items': items, 'n': len(items)}
