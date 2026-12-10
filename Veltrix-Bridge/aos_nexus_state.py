#!/usr/bin/env python3
"""夜莺 N3 · Project State Registry + 事件总线。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STATE = ROOT / 'aos' / 'nexus' / 'state'
EVENTS = ROOT / 'aos' / 'nexus' / 'events.jsonl'

EVENT_TYPES = (
    'task.started', 'task.progress', 'task.blocked', 'task.completed',
    'code.changed', 'feature.updated', 'test.completed',
    'handoff.requested', 'handoff.accepted', 'memory.updated',
)


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def _proj_path(project_id: str) -> Path:
    return STATE / f'{project_id}.json'


def get(project_id: str) -> dict:
    p = _proj_path(project_id)
    if p.is_file():
        return json.loads(p.read_text(encoding='utf-8'))
    return {
        'schema': 'veltrix.nexus.project_state/v1',
        'project_id': project_id,
        'version': 0,
        'branch': None,
        'features_done': [],
        'features_wip': [],
        'tasks_active': [],
        'tasks_done': [],
        'tasks_open': [],
        'defects': [],
        'files_touched': [],
        'owner': None,
        'latest_commit': None,
        'test_status': None,
        'release_status': None,
        'updated_at': None,
    }


def update(project_id: str, patch: dict, *, agent: str | None = None) -> dict:
    st = get(project_id)
    ver = int(st.get('version') or 0) + 1
    for k, v in patch.items():
        if k in ('schema', 'project_id'):
            continue
        if k == 'version':
            continue
        st[k] = v
    st['version'] = ver
    st['updated_at'] = now()
    st['updated_by'] = agent
    _write(_proj_path(project_id), st)
    return {'ok': True, 'state': st}


def emit(event_type: str, *, project_id: str | None = None, task_id: str | None = None,
         agent: str | None = None, payload: dict | None = None) -> dict:
    if event_type not in EVENT_TYPES:
        return {'ok': False, 'error': 'unknown_event', 'allowed': list(EVENT_TYPES)}
    ev = {
        'id': uuid.uuid4().hex,
        'type': event_type,
        'version': 1,
        'project_id': project_id,
        'task_id': task_id,
        'agent': agent,
        'payload': payload or {},
        'at': now(),
    }
    EVENTS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with EVENTS.open('a', encoding='utf-8') as f:
        f.write(json.dumps(ev, ensure_ascii=False) + '\n')
    return {'ok': True, 'event': ev}


def recent_events(*, project_id: str | None = None, limit: int = 30) -> dict:
    rows = []
    if EVENTS.is_file():
        for line in EVENTS.read_text(encoding='utf-8').splitlines():
            if not line.strip():
                continue
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if project_id and e.get('project_id') != project_id:
                continue
            rows.append(e)
    return {'ok': True, 'n': len(rows[-limit:]), 'events': rows[-limit:]}


def sync_from_git(project_id: str, repo: Path, *, agent: str = 'system') -> dict:
    import subprocess
    branch = commit = None
    try:
        branch = subprocess.check_output(
            ['git', '-C', str(repo), 'rev-parse', '--abbrev-ref', 'HEAD'],
            text=True, timeout=8).strip()
        commit = subprocess.check_output(
            ['git', '-C', str(repo), 'rev-parse', '--short', 'HEAD'],
            text=True, timeout=8).strip()
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired, FileNotFoundError):
        pass
    patch = {}
    if branch:
        patch['branch'] = branch
    if commit:
        patch['latest_commit'] = commit
    if not patch:
        return {'ok': False, 'error': 'git_unavailable'}
    r = update(project_id, patch, agent=agent)
    emit('code.changed', project_id=project_id, agent=agent,
         payload={'branch': branch, 'commit': commit})
    return r
