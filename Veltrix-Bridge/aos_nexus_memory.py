#!/usr/bin/env python3
"""夜莺 N3 · Nexus Shared Memory — 六层统一共享记忆。

本地 DB(JSONL) 实时；Git 工程史；Notion 钩子可选。
不得假设可读其他 AI 私有会话。
"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
MEM = ROOT / 'aos' / 'nexus' / 'memory'
LAYERS = (
    'user_long',       # 1 用户长期
    'project_long',    # 2 项目长期
    'task_live',       # 3 实时任务
    'agent_work',      # 4 智能体工作
    'evidence',        # 5 工程证据
    'experience',      # 6 经验
)
SOURCES = ('user_stated', 'user_approved', 'ai_suggestion', 'unconfirmed', 'superseded')


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _layer_path(layer: str, project_id: str | None = None) -> Path:
    if layer not in LAYERS:
        raise ValueError(f'unknown_layer:{layer}')
    if project_id:
        return MEM / layer / f'{project_id}.jsonl'
    return MEM / layer / '_global.jsonl'


def put(layer: str, content: dict, *, project_id: str | None = None,
        source: str = 'ai_suggestion', agent: str | None = None,
        tags: list | None = None) -> dict:
    if source not in SOURCES:
        return {'ok': False, 'error': 'bad_source', 'allowed': list(SOURCES)}
    text = json.dumps(content, ensure_ascii=False)
    if any(k in text.lower() for k in ('api_key', 'password', 'secret=', 'bearer ')):
        return {'ok': False, 'error': 'secrets_forbidden'}
    entry = {
        'id': uuid.uuid4().hex,
        'layer': layer,
        'project_id': project_id,
        'source': source,
        'agent': agent,
        'tags': tags or [],
        'content': content,
        'version': 1,
        'at': now(),
        'superseded_by': None,
    }
    path = _layer_path(layer, project_id)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with path.open('a', encoding='utf-8') as f:
        f.write(json.dumps(entry, ensure_ascii=False) + '\n')
    return {'ok': True, 'entry': entry}


def query(layer: str, *, project_id: str | None = None, limit: int = 30,
          source: str | None = None, tag: str | None = None) -> dict:
    path = _layer_path(layer, project_id)
    rows = []
    if path.is_file():
        for line in path.read_text(encoding='utf-8').splitlines():
            if not line.strip():
                continue
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if e.get('superseded_by'):
                continue
            if source and e.get('source') != source:
                continue
            if tag and tag not in (e.get('tags') or []):
                continue
            rows.append(e)
    rows = rows[-limit:]
    return {'ok': True, 'layer': layer, 'project_id': project_id, 'n': len(rows), 'entries': rows}


def supersede(layer: str, entry_id: str, *, project_id: str | None = None,
              reason: str = '') -> dict:
    path = _layer_path(layer, project_id)
    if not path.is_file():
        return {'ok': False, 'error': 'not_found'}
    lines = path.read_text(encoding='utf-8').splitlines()
    out = []
    found = False
    for line in lines:
        if not line.strip():
            continue
        e = json.loads(line)
        if e.get('id') == entry_id:
            e['superseded_by'] = 'manual'
            e['supersede_reason'] = reason
            e['superseded_at'] = now()
            found = True
        out.append(json.dumps(e, ensure_ascii=False))
    path.write_text('\n'.join(out) + '\n', encoding='utf-8')
    return {'ok': found, 'id': entry_id}


def user_context_pack(project_id: str | None = None) -> dict:
    """供智能体装载：只含必要摘要，不全量历史。"""
    pack = {
        'user_requirements': query('user_long', limit=20, source='user_stated').get('entries', []),
        'approved': query('user_long', limit=20, source='user_approved').get('entries', []),
        'project': query('project_long', project_id=project_id, limit=15).get('entries', []) if project_id else [],
        'live_tasks': query('task_live', project_id=project_id, limit=10).get('entries', []) if project_id else [],
        'note': '区分 user_stated / user_approved / ai_suggestion；不得冒充用户要求',
    }
    return {'ok': True, 'pack': pack}


def seed_defaults() -> dict:
    """写入夜莺基线用户上下文（明确要求，非推测）。"""
    items = [
        {'key': 'charter', 'text': '遵守 VELTRIX Charter；HARD_RISK 优先于 preapproved'},
        {'key': 'no_daily_medcore', 'text': '不启动日常 MedCore；优先隔离 QA'},
        {'key': 'no_reboot', 'text': '不得擅自重启整机'},
        {'key': 'nexus_goal', 'text': '用户可自然使用；三 AI 共享记忆与接管；防重复开发'},
        {'key': 'inherit', 'text': '继承全部现有 AOS；禁止推倒重来'},
    ]
    written = []
    for it in items:
        r = put('user_long', it, source='user_stated', agent='system', tags=['nexus', 'seed'])
        if r.get('ok'):
            written.append(r['entry']['id'])
    return {'ok': True, 'seeded': len(written)}
