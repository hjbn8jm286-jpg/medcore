#!/usr/bin/env python3
"""PARADOX P11 · 中文报告（真实成果/失败/资源，不要求用户记内部编号）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def render() -> dict:
    sections = []
    try:
        from aos_paradox_worlds import summary_zh, list_worlds
        sections.append(summary_zh())
        lw = list_worlds(status='all')
        for w in (lw.get('worlds') or [])[:5]:
            sections.append(f"  · 「{w.get('title')}」状态 {w.get('status')}（路线：{w.get('route')}）")
    except Exception as e:
        sections.append(f'【平行世界】{e}')
    try:
        from aos_paradox_dream import summary_zh as d
        sections.append(d())
    except Exception as e:
        sections.append(f'【梦境】{e}')
    try:
        from aos_paradox_archive import list_failures
        f = list_failures(5)
        sections.append(f"【失败馆】{f.get('n')} 条")
        for item in f.get('items') or []:
            sections.append(f"  · {item.get('id')}: {(item.get('reason') or '')[:60]}")
    except Exception as e:
        sections.append(f'【失败馆】{e}')
    try:
        from aos_vitalis_qi import summary_zh as q
        sections.append(q())
    except Exception:
        pass
    text = '【PARADOX 平行演化】\n\n' + '\n\n'.join(sections)
    return {'ok': True, 'reply': text, 'at': now()}
