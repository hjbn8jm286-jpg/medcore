#!/usr/bin/env python3
"""PARADOX P4 · 数字梦境：无高优任务且资源充足时的受控开放探索。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
DREAMS = ROOT / 'aos' / 'paradox' / 'dreams'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _eligible() -> dict:
    try:
        from aos_vitalis_yinyang import decide
        yy = decide()
        if yy.get('mode') == 'yang' and yy.get('high_value_work'):
            return {'ok': False, 'reason': 'high_priority_work_present', 'yinyang': yy}
    except Exception:
        pass
    try:
        from aos_vitalis_qi import allocate
        if not allocate().get('allow'):
            return {'ok': False, 'reason': 'qi_gate'}
    except Exception:
        pass
    try:
        from aos_liberty_freedom import allow
        if not allow('explore').get('ok'):
            return {'ok': False, 'reason': 'freedom_denied'}
    except Exception:
        pass
    return {'ok': True}


def start(*, theme: str | None = None, budget_units: int = 2) -> dict:
    el = _eligible()
    if not el.get('ok'):
        return {'ok': False, **el, 'note': '有高优任务或资源不足时不进入梦境'}
    if budget_units > 3:
        return {'ok': False, 'error': 'dream_budget_cap', 'max': 3}
    theme = (theme or 'VELTRIX 架构改进与协作创新').strip()[:200]
    from aos_paradox_worlds import create_world
    w = create_world(
        title=f'梦境·{theme[:30]}',
        hypothesis=f'开放探索：{theme}',
        route='dream_explore',
        budget_units=budget_units,
        acceptance=['resource_capped', 'stop_if_low_value', 'recorded'],
    )
    if not w.get('ok'):
        return w
    wid = w['world']['id']
    # 登记 liberty explore
    try:
        from aos_liberty_autonomy import start_explore
        ex = start_explore(topic=f'[梦境] {theme}', by='paradox-dream', budget_units=budget_units)
    except Exception as e:
        ex = {'ok': False, 'error': str(e)[:120]}
    doc = {
        'schema': 'veltrix.paradox.dream/v1',
        'theme': theme,
        'world_id': wid,
        'explore': ex,
        'status': 'active',
        'findings': [],
        'stopped_low_value': False,
        'at': now(),
        'terminate_when': ['budget_exhausted', 'low_value', 'user_stop'],
    }
    DREAMS.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = DREAMS / f'{wid}.json'
    path.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    path.chmod(0o600)
    return {'ok': True, 'dream': doc}


def stop(world_id: str, *, reason: str = 'user') -> dict:
    p = DREAMS / f'{world_id}.json'
    if p.is_file():
        doc = json.loads(p.read_text(encoding='utf-8'))
        doc['status'] = 'stopped'
        doc['stop_reason'] = reason
        doc['stopped_low_value'] = reason == 'low_value'
        p.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    from aos_paradox_worlds import close_world
    return {'ok': True, 'close': close_world(world_id, reason=f'dream:{reason}')}


def latest_findings(limit: int = 5) -> dict:
    if not DREAMS.is_dir():
        return {'ok': True, 'findings': [], 'n': 0}
    items = []
    for p in sorted(DREAMS.glob('*.json'), key=lambda x: x.stat().st_mtime, reverse=True)[:limit]:
        try:
            items.append(json.loads(p.read_text(encoding='utf-8')))
        except Exception:
            pass
    return {'ok': True, 'findings': items, 'n': len(items)}


def summary_zh() -> str:
    f = latest_findings()
    lines = ['【梦境】', f'· 近期探索记录：{f.get("n")}']
    for d in f.get('findings') or []:
        lines.append(f"· {d.get('theme')} [{d.get('status')}] world={d.get('world_id')}")
    if not f.get('findings'):
        lines.append('· 今日尚无梦境发现（如实）')
    return '\n'.join(lines)
