#!/usr/bin/env python3
"""OMNIVERSE O10–O11 · Multiverse Manager（逻辑宇宙，不新建八套库）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STATE = ROOT / 'aos' / 'omniverse' / 'universes.json'

UNIVERSES = {
    'U1': {'name': '操作系统宇宙', 'scope': 'nodes/os', 'modules': ['nodes', 'aos_omniverse_computer']},
    'U2': {'name': '应用程序宇宙', 'scope': 'apps', 'modules': ['apps', 'aos_omniverse_computer']},
    'U3': {'name': '互联网宇宙', 'scope': 'web', 'modules': ['aos_omniverse_web', 'notion']},
    'U4': {'name': '个人设备宇宙', 'scope': 'mobile', 'modules': ['aos_omniverse_gateway', 'aos_telegram']},
    'U5': {'name': '知识与记忆宇宙', 'scope': 'knowledge', 'modules': ['aos_nexus_memory', 'aos_vitalis_blood']},
    'U6': {'name': '软件研发宇宙', 'scope': 'rd', 'modules': ['aos_goal', 'aos_titan', 'aos_rd']},
    'U7': {'name': '媒体与创作宇宙', 'scope': 'media', 'modules': ['aos_media', 'aos_omniverse_media']},
    'U8': {'name': '个人工作流宇宙', 'scope': 'workflow', 'modules': ['aos_workflows', 'aos_cortex_cells']},
}


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def load() -> dict:
    if STATE.is_file():
        try:
            return json.loads(STATE.read_text(encoding='utf-8'))
        except Exception:
            pass
    doc = {
        'schema': 'veltrix.omniverse.universes/v1',
        'universes': {
            uid: {**meta, 'status': 'registered', 'experiments': [], 'updated_at': now()}
            for uid, meta in UNIVERSES.items()
        },
        'cross_collab_allowed': True,
        'note': '逻辑管理域；不要求八套独立数据库',
        'at': now(),
    }
    STATE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    STATE.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    try:
        STATE.chmod(0o600)
    except OSError:
        pass
    return doc


def status() -> dict:
    return load()


def spawn_experiment(universe_id: str, *, title: str, hypothesis: str) -> dict:
    """从指定现实宇宙派生 PARADOX 实验世界（无凭据）。"""
    uid = (universe_id or '').upper()
    if uid not in UNIVERSES:
        return {'ok': False, 'error': 'unknown_universe', 'allowed': list(UNIVERSES)}
    from aos_paradox_worlds import create_world
    r = create_world(
        title=f'{uid}·{title[:40]}',
        hypothesis=f'[{uid} {UNIVERSES[uid]["name"]}] {hypothesis}',
        route=f'omniverse:{uid}',
        budget_units=2,
        acceptance=['no_prod_credentials', 'isolated', 'budget_capped'],
    )
    if r.get('ok'):
        doc = load()
        doc['universes'][uid].setdefault('experiments', []).append({
            'world_id': r['world']['id'], 'at': now(), 'title': title[:80],
        })
        doc['universes'][uid]['updated_at'] = now()
        STATE.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return r


def summary_zh() -> str:
    doc = load()
    lines = ['【多元宇宙】']
    for uid, u in (doc.get('universes') or {}).items():
        n = len(u.get('experiments') or [])
        lines.append(f"· {uid} {u.get('name')} · 实验世界 {n}")
    return '\n'.join(lines)
