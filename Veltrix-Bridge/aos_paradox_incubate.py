#!/usr/bin/env python3
"""PARADOX P10 · 意外发现与创新孵化。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
IDEAS = ROOT / 'aos' / 'paradox' / 'incubator'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def capture(*, idea: str, uniqueness: float = 0.5, feasibility: float = 0.5,
            user_value: float = 0.5, cost: float = 0.5, risk: str = 'low',
            related_projects: list | None = None) -> dict:
    import uuid
    iid = 'I-' + uuid.uuid4().hex[:10]
    score = (uniqueness + feasibility + user_value) / 3.0 - cost * 0.2
    doc = {
        'schema': 'veltrix.paradox.idea/v1',
        'id': iid,
        'idea': idea[:800],
        'scores': {
            'uniqueness': uniqueness, 'feasibility': feasibility,
            'user_value': user_value, 'cost': cost, 'risk': risk,
            'aggregate': round(score, 3),
        },
        'related_projects': related_projects or [],
        'status': 'candidate',
        'formal_project': False,
        'at': now(),
    }
    # 低成本可回滚 → 可开隔离原型世界
    if score >= 0.45 and risk in ('low', 'med', 'medium') and cost <= 0.6:
        from aos_paradox_worlds import create_world
        w = create_world(
            title=f'孵化·{idea[:24]}',
            hypothesis=idea,
            route='incubate_prototype',
            budget_units=2,
        )
        doc['prototype_world'] = (w.get('world') or {}).get('id') if w.get('ok') else None
        doc['status'] = 'prototyping' if w.get('ok') else 'candidate'
        doc['prototype'] = w
    IDEAS.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = IDEAS / f'{iid}.json'
    path.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    path.chmod(0o600)
    return {
        'ok': True, 'idea': doc,
        'note': '正式立项/商业发布/重大投入须用户决定',
    }
