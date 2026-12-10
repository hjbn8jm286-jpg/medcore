#!/usr/bin/env python3
"""G11 · 记忆统一只读门面：聚合多套记忆，不破坏旧仓。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def snapshot(*, limit: int = 8) -> dict:
    stores = {}
    # 1) Nexus memory
    try:
        from aos_nexus_memory import query
        stores['nexus_user_long'] = query('user_long', limit=limit, source='user_stated')
    except Exception as e:
        stores['nexus_user_long'] = {'ok': False, 'error': str(e)[:120]}
    # 2) classic memory.py
    try:
        import memory
        if hasattr(memory, 'recent'):
            stores['tri_memory_recent'] = memory.recent(limit=limit)
        elif hasattr(memory, 'list'):
            stores['tri_memory_list'] = memory.list(limit=limit)
        else:
            stores['tri_memory'] = {'ok': True, 'note': 'memory module present; no recent API'}
    except Exception as e:
        stores['tri_memory'] = {'ok': False, 'error': str(e)[:120]}
    # 3) experience
    try:
        from aos_experience import snapshot as exp_snap
        stores['experience'] = exp_snap()
    except Exception as e:
        stores['experience'] = {'ok': False, 'error': str(e)[:120]}
    # 4) project memory logs (tail)
    proj_logs = {}
    mem = ROOT / 'aos' / 'projects' / 'memory'
    if mem.is_dir():
        for d in sorted(mem.iterdir())[:8]:
            log = d / 'log.jsonl'
            if log.is_file():
                lines = log.read_text(encoding='utf-8').splitlines()[-3:]
                proj_logs[d.name] = lines
    stores['project_memory_tails'] = proj_logs

    return {
        'schema': 'veltrix.memory.facade/v1',
        'at': now(),
        'canonical_read': 'aos_memory_facade.snapshot',
        'legacy_stores': ['aos_nexus_memory', 'memory', 'aos_experience', 'projects/memory'],
        'migration': 'read_via_facade; writes still go to originating store until cutover',
        'stores': stores,
    }


def handle_nl(text: str) -> dict | None:
    import re
    t = (text or '').strip()
    if not re.search(r'(统一记忆|记忆门面|记忆汇总|有哪些记忆库)', t):
        return None
    snap = snapshot()
    lines = ['【记忆统一门面 · 只读】', '多套并存，经此汇总；未做破坏性合并。', '']
    for k, v in (snap.get('stores') or {}).items():
        if k == 'project_memory_tails':
            lines.append(f"· project_memory: {len(v or {})} 项目有日志尾")
        elif isinstance(v, dict) and v.get('error'):
            lines.append(f"· {k}: 不可用 ({v.get('error')})")
        else:
            lines.append(f"· {k}: 可读")
    return {'ok': True, 'intent': 'memory_facade', 'reply': '\n'.join(lines), 'result': snap}
