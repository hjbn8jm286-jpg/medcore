#!/usr/bin/env python3
"""夜莺 N6 · 任务上下文自动装载（摘要 + 按需，不全量塞入）。"""
from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def build_pack(*, project_id: str | None = None, task_id: str | None = None,
               agent: str | None = None, intent: str | None = None) -> dict:
    pack = {
        'schema': 'veltrix.nexus.context_pack/v1',
        'at': now(),
        'project_id': project_id,
        'task_id': task_id,
        'agent': agent,
        'intent': intent,
        'user_goal': None,
        'norms': [],
        'features': [],
        'task_state': None,
        'peer_progress': [],
        'code_hints': [],
        'decisions': [],
        'known_issues': [],
        'constraints': [],
        'acceptance': [],
        'token_note': 'structured summary only; do not dump full history',
    }
    try:
        from aos_nexus_memory import user_context_pack, query
        uc = user_context_pack(project_id).get('pack', {})
        reqs = uc.get('user_requirements') or []
        if reqs:
            pack['user_goal'] = (reqs[-1].get('content') or {})
        pack['norms'] = [
            (e.get('content') or {}).get('text') or str(e.get('content'))
            for e in (uc.get('approved') or [])[-8:]
        ]
        pack['constraints'] = [
            (e.get('content') or {}).get('text') or str(e.get('content'))
            for e in reqs[-10:]
        ]
        if project_id:
            pack['decisions'] = [
                e.get('content') for e in
                query('project_long', project_id=project_id, limit=8).get('entries', [])
            ]
            pack['known_issues'] = [
                e.get('content') for e in
                query('agent_work', project_id=project_id, limit=5,
                      tag='issue').get('entries', [])
            ]
    except Exception as e:
        pack['memory_error'] = str(e)[:120]

    try:
        from aos_nexus_state import get as get_state, recent_events
        if project_id:
            pack['task_state'] = get_state(project_id)
            pack['peer_progress'] = recent_events(project_id=project_id, limit=10).get('events', [])
    except Exception as e:
        pack['state_error'] = str(e)[:120]

    try:
        from aos_nexus_features import search, load
        if project_id and intent:
            pack['features'] = [h['feature'] for h in
                                search(project_id, intent, limit=5).get('hits', [])]
        elif project_id:
            feats = list(load(project_id).get('features', {}).values())[:8]
            pack['features'] = feats
    except Exception as e:
        pack['feature_error'] = str(e)[:120]

    try:
        from aos_nexus_bus import receive
        if agent:
            msgs = receive(agent, limit=5).get('messages', [])
            pack['peer_progress'] = (pack.get('peer_progress') or []) + [
                {'bus': m.get('id'), 'from': m.get('sender'), 'type': m.get('type'),
                 'content': (m.get('content') or '')[:200]}
                for m in msgs
            ]
    except Exception:
        pass

    try:
        from aos_nexus_handoff import list_pending
        if agent:
            pack['pending_handoffs'] = list_pending(to_agent=agent, limit=3).get('handoffs', [])
    except Exception:
        pass

    # 写入实时任务记忆摘要（非全量）
    try:
        from aos_nexus_memory import put
        put('task_live', {
            'task_id': task_id, 'agent': agent, 'intent': (intent or '')[:300],
            'loaded': True,
        }, project_id=project_id, source='ai_suggestion', agent=agent or 'system',
            tags=['context_pack'])
    except Exception:
        pass

    return {'ok': True, 'pack': pack}
