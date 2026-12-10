#!/usr/bin/env python3
"""CORTEX C7 · 创造性探索引擎（创意池；重大成本项需用户批准）。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
POOL = ROOT / 'aos' / 'cortex' / 'ideas.jsonl'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def propose(kind: str, title: str, detail: str, *, cost: str = 'low',
            needs_user: bool = False) -> dict:
    idea = {
        'id': 'IDEA-' + uuid.uuid4().hex[:10],
        'kind': kind,
        'title': title,
        'detail': detail,
        'cost': cost,
        'needs_user_approval': needs_user or cost in ('high', 'paid'),
        'status': 'proposed',
        'at': now(),
    }
    POOL.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with POOL.open('a', encoding='utf-8') as f:
        f.write(json.dumps(idea, ensure_ascii=False) + '\n')
    return {'ok': True, 'idea': idea}


def explore_for(objective: str) -> dict:
    ideas = [
        propose('workflow', '能力组合：研究→架构→工厂→测试',
                f'针对「{objective[:80]}」复用已有 TITAN/Nexus 单元', cost='low'),
        propose('optimization', '把重复 NL 查询提炼为 skill',
                '对高频「进度/能力」查询 mint skill', cost='low'),
        propose('product', '新软件构想需用户确认定位',
                '未经批准不改变产品定位、不启动高成本项目', cost='high', needs_user=True),
    ]
    # isolation experiment only for low-cost
    from aos_cortex_cells import compose_workflow, run_workflow, register_cell
    c = register_cell(name='explore-factory', cap_id='aos.titan.factory',
                      inputs=['goal'], outputs=['app'])['cell']['id']
    w = compose_workflow('creative_probe', [c], goal='创造性隔离小实验软件')
    # do not auto-run high cost; run only low
    rr = run_workflow(w['workflow']['id'])
    return {
        'ok': True,
        'ideas': [i['idea'] for i in ideas],
        'experiment': {'workflow': w['workflow']['id'], 'verified': rr.get('ok')},
        'note': '高成本/产品定位变更仍需用户批准',
    }


def list_ideas(limit: int = 20) -> dict:
    rows = []
    if POOL.is_file():
        for line in POOL.read_text(encoding='utf-8').splitlines()[-limit:]:
            if line.strip():
                rows.append(json.loads(line))
    return {'ok': True, 'n': len(rows), 'ideas': rows}
