#!/usr/bin/env python3
"""OMNIVERSE · 跨端共享任务/对话状态（Telegram / iPhone / iPad / Mac）。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STORE = ROOT / 'aos' / 'omniverse' / 'shared_state.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _load() -> dict:
    if STORE.is_file():
        try:
            return json.loads(STORE.read_text(encoding='utf-8'))
        except Exception:
            pass
    return {
        'schema': 'veltrix.omniverse.shared/v1',
        'tasks': {},
        'dialog': [],
        'notifications': [],
        'updated_at': None,
    }


def _save(doc: dict) -> dict:
    doc['updated_at'] = now()
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = STORE.with_suffix('.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(STORE)
    return doc


def upsert_task(*, title: str, status: str = 'open', source: str = 'unknown',
                meta: dict | None = None, task_id: str | None = None) -> dict:
    doc = _load()
    tid = task_id or ('T-' + uuid.uuid4().hex[:10])
    prev = (doc.get('tasks') or {}).get(tid) or {}
    doc.setdefault('tasks', {})[tid] = {
        **prev,
        'id': tid,
        'title': title[:200],
        'status': status,
        'source': source,
        'meta': meta or {},
        'updated_at': now(),
        'created_at': prev.get('created_at') or now(),
    }
    _save(doc)
    return {'ok': True, 'task': doc['tasks'][tid]}


def list_tasks(limit: int = 30) -> dict:
    doc = _load()
    items = sorted((doc.get('tasks') or {}).values(), key=lambda t: t.get('updated_at') or '', reverse=True)
    return {'ok': True, 'tasks': items[:limit], 'updated_at': doc.get('updated_at')}


def append_dialog(*, role: str, text: str, client: str) -> dict:
    doc = _load()
    doc.setdefault('dialog', []).append({
        'id': uuid.uuid4().hex[:10], 'at': now(),
        'role': role, 'text': (text or '')[:2000], 'client': client,
    })
    doc['dialog'] = doc['dialog'][-80:]
    _save(doc)
    return {'ok': True, 'n': len(doc['dialog'])}


def snapshot() -> dict:
    doc = _load()
    return {
        'ok': True,
        'updated_at': doc.get('updated_at'),
        'tasks_n': len(doc.get('tasks') or {}),
        'dialog_n': len(doc.get('dialog') or []),
        'tasks': list_tasks(10).get('tasks'),
        'dialog_tail': (doc.get('dialog') or [])[-8:],
    }
