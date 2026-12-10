#!/usr/bin/env python3
"""VITALIS V2 · 血循环：知识/经验/上下文精准流动（复用 nexus memory/features/experience）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def snapshot(project_id: str = 'veltrix-aos') -> dict:
    out = {'schema': 'veltrix.vitalis.blood/v1', 'at': now(), 'project_id': project_id}
    try:
        from aos_nexus_memory import query
        recent = query('experience', limit=6)
        user = query('user_long', limit=4, source='user_stated')
        out['experience_n'] = len(recent.get('entries') or [])
        out['user_stated_n'] = len(user.get('entries') or [])
        out['recent_experience'] = [
            {'id': e.get('id'), 'at': e.get('at'), 'tags': e.get('tags')}
            for e in (recent.get('entries') or [])[-4:]
        ]
    except Exception as e:
        out['memory_error'] = str(e)[:160]
    try:
        from aos_nexus_features import load
        reg = load(project_id)
        out['features_n'] = len(reg.get('features') or {})
    except Exception as e:
        out['features_error'] = str(e)[:120]
    try:
        from aos_experience import snapshot as exp_snap
        out['experience_engine'] = exp_snap()
    except Exception as e:
        out['experience_error'] = str(e)[:120]
    try:
        from aos_nexus_context import build_pack
        pack = build_pack(project_id=project_id, query='vitalis blood')
        out['context_pack_keys'] = list(pack.keys())[:12] if isinstance(pack, dict) else []
    except Exception as e:
        out['context_error'] = str(e)[:120]
    out['ok'] = 'memory_error' not in out
    return out


def circulate(*, content: dict, layer: str = 'experience', agent: str = 'system',
              tags: list | None = None, verify_note: str = '') -> dict:
    """提炼后写入共享记忆；不扩大权限。"""
    try:
        from aos_nexus_memory import put
        body = dict(content or {})
        body['_vitalis'] = {'verified': bool(verify_note), 'verify_note': verify_note[:200], 'at': now()}
        r = put(layer, body, source='ai_suggestion', agent=agent, tags=(tags or []) + ['vitalis', 'blood'])
        return {'ok': True, 'put': r, 'at': now()}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200]}


def fetch_for_task(query: str, *, project_id: str = 'veltrix-aos', limit: int = 8) -> dict:
    """按需精准取血，不要求全量读取。"""
    out = {'ok': True, 'query': query, 'at': now()}
    try:
        from aos_nexus_context import build_pack
        out['pack'] = build_pack(project_id=project_id, query=query)
    except Exception as e:
        out['pack_error'] = str(e)[:160]
    try:
        from aos_nexus_features import search, anti_duplication_gate
        out['features'] = search(project_id, query, limit=limit)
        out['dupe_gate'] = anti_duplication_gate(project_id, query)
    except Exception as e:
        out['features_error'] = str(e)[:120]
    try:
        from aos_nexus_memory import query as mem_q
        out['memory'] = mem_q('experience', limit=limit)
    except Exception as e:
        out['memory_error'] = str(e)[:120]
    return out


def summary_zh(snap: dict | None = None) -> str:
    s = snap or snapshot()
    return '\n'.join([
        '【血】知识与经验流动',
        f"· 功能资产：{s.get('features_n', '未知')} 项",
        f"· 近期经验条目：{s.get('experience_n', '未知')}",
        f"· 用户明确要求：{s.get('user_stated_n', '未知')}",
        '· 取用方式：按任务精准拉取，不全量广播',
    ])
