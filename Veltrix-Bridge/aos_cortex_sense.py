#!/usr/bin/env python3
"""CORTEX C2 · 全域环境感知（事件驱动 + 低频必要检测；无屏幕/麦/摄像头）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
SENSE = ROOT / 'aos' / 'cortex' / 'sense.jsonl'
STATE = ROOT / 'aos' / 'cortex' / 'sense_state.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _append(ev: dict) -> None:
    SENSE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with SENSE.open('a', encoding='utf-8') as f:
        f.write(json.dumps(ev, ensure_ascii=False) + '\n')


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)


def snapshot_events() -> dict:
    """聚合现有 Nexus 事件 + 资源压力 + AI 待读，不高频轮询。"""
    events = []
    try:
        from aos_nexus_state import recent_events
        for e in recent_events(limit=20).get('events', []):
            events.append({'kind': 'nexus.' + (e.get('type') or 'event'), 'payload': e})
    except Exception as e:
        events.append({'kind': 'nexus.error', 'payload': {'error': str(e)[:120]}})

    try:
        import resources
        snap = resources.snapshot()
        mem = snap.get('memory') if isinstance(snap, dict) else {}
        events.append({
            'kind': 'resource.pressure',
            'payload': {
                'level': (mem or snap).get('level') if isinstance(mem or snap, dict) else None,
                'parallelism': (mem or {}).get('parallelism') if isinstance(mem, dict) else None,
            },
        })
    except Exception as e:
        events.append({'kind': 'resource.error', 'payload': {'error': str(e)[:120]}})

    try:
        from aos_nexus_bus import offline_pending
        for a in ('cursor', 'codex', 'deepseek'):
            events.append({'kind': 'ai.pending', 'payload': {'agent': a, 'n': offline_pending(a).get('pending', 0)}})
    except Exception:
        pass

    try:
        from aos_titan_goal import list_engines
        for eng in list_engines(limit=5):
            events.append({
                'kind': 'project.progress',
                'payload': {
                    'engine': eng.get('id'),
                    'status': eng.get('status'),
                    'progress': eng.get('progress'),
                },
            })
    except Exception:
        pass

    for ev in events:
        ev['at'] = now()
        _append(ev)

    state = {'at': now(), 'n': len(events), 'kinds': sorted({e['kind'] for e in events})}
    _write(STATE, state)
    return {'ok': True, 'n': len(events), 'events': events[-30:], 'state': state}
