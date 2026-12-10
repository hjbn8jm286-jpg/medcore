#!/usr/bin/env python3
"""SENTINEL S5 · 长期目标登记（仅用户明确批准；不得擅自创造战略目标）。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
GOALS = ROOT / 'aos' / 'sentinel' / 'long_goals.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass


def load() -> dict:
    if GOALS.is_file():
        return json.loads(GOALS.read_text(encoding='utf-8'))
    return {'schema': 'veltrix.sentinel.long_goals/v1', 'goals': {}, 'updated_at': None}


def seed_user_stated() -> dict:
    """从 Nexus 用户明确要求播种（source=user_stated），不发明新战略。"""
    g = load()
    defaults = [
        ('quality-medcore', '提高 MedCore 的软件质量（隔离 QA，不启日常）'),
        ('cross-platform', '完善跨平台兼容性'),
        ('veltrix-capacity', '扩大 Veltrix 的实际生产能力'),
        ('anti-dupe', '减少重复开发'),
        ('ai-collab', '提高三个 AI 的协作效率'),
        ('cost-down', '降低不必要的 AI 消耗'),
        ('personal-infra', '完善个人数字基础设施'),
    ]
    for gid, text in defaults:
        if gid in g['goals']:
            continue
        g['goals'][gid] = {
            'id': gid,
            'text': text,
            'source': 'user_stated_seed',
            'active': True,
            'at': now(),
        }
    g['updated_at'] = now()
    _write(GOALS, g)
    try:
        from aos_nexus_memory import put
        for item in g['goals'].values():
            put('user_long', {'key': item['id'], 'text': item['text']},
                source='user_stated', agent='system', tags=['sentinel', 'long_goal'])
    except Exception:
        pass
    return {'ok': True, 'n': len(g['goals']), 'goals': list(g['goals'].values())}


def add_goal(text: str, *, approved_by_user: bool = False) -> dict:
    if not approved_by_user:
        return {'ok': False, 'error': 'long_goals_require_user_approval'}
    g = load()
    gid = 'LG-' + uuid.uuid4().hex[:8]
    g['goals'][gid] = {'id': gid, 'text': text, 'source': 'user_approved', 'active': True, 'at': now()}
    g['updated_at'] = now()
    _write(GOALS, g)
    return {'ok': True, 'goal': g['goals'][gid]}


def list_goals() -> dict:
    g = load()
    return {'ok': True, 'goals': [x for x in g.get('goals', {}).values() if x.get('active')]}
