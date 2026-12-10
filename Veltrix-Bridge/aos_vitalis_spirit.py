#!/usr/bin/env python3
"""VITALIS V8 · 神：战略认知与候选目标池（复用 discover/potential/sentinel_goals）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
POOL = ROOT / 'aos' / 'vitalis' / 'goal_pool.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(path)


def analyze(*, heavy: bool = False) -> dict:
    out = {'schema': 'veltrix.vitalis.spirit/v1', 'at': now(), 'candidates': []}
    # 轻量：读已有候选池 / SENTINEL 任务，避免报告路径同步跑 discover
    try:
        from aos_sentinel_pool import list_tasks
        for t in (list_tasks(limit=8).get('tasks') or [])[:8]:
            out['candidates'].append({
                'title': t.get('title') or t.get('id'),
                'source': 'sentinel_pool',
                'value': float(((t.get('score') or {}).get('net') or 0.5)),
                'risk': t.get('risk') or 'low',
            })
    except Exception as e:
        out['pool_error'] = str(e)[:100]
    if heavy:
        try:
            from aos_sentinel_discover import discover
            d = discover()
            for f in (d.get('findings') or [])[:8]:
                out['candidates'].append({
                    'title': f.get('title') or str(f)[:120],
                    'source': 'discover',
                    'value': 0.6,
                    'risk': f.get('risk') or 'low',
                })
        except Exception as e:
            out['discover_error'] = str(e)[:120]
        try:
            from aos_cortex_potential import scorecard
            out['potential'] = scorecard()
        except Exception as e:
            out['potential_error'] = str(e)[:100]
    out['autonomy'] = {'deferred': not heavy, 'note': '重型发现仅 heavy=True'}
    risk_w = {'low': 0, 'med': 0.15, 'medium': 0.15, 'high': 0.4}
    for c in out['candidates']:
        c['score'] = float(c.get('value') or 0.5) - risk_w.get(str(c.get('risk') or 'low').lower(), 0.2)
    out['candidates'].sort(key=lambda x: x.get('score', 0), reverse=True)
    _write(POOL, {'at': now(), 'candidates': out['candidates'][:20]})
    out['ok'] = True
    return out


def top_suggestions(n: int = 5) -> dict:
    a = analyze()
    return {
        'ok': True,
        'suggestions': (a.get('candidates') or [])[:n],
        'note': '已授权范围内可自主推进；重大新目标须用户决定',
        'at': now(),
    }


def summary_zh() -> str:
    t = top_suggestions(5)
    lines = ['【神】战略认知', f"· 候选目标：{len(t.get('suggestions') or [])} 项（按收益/风险排序）"]
    for i, s in enumerate(t.get('suggestions') or [], 1):
        lines.append(f"  {i}. {s.get('title')}（score={round(s.get('score', 0), 2)}）")
    if not t.get('suggestions'):
        lines.append('· 暂无高置信候选（如实，不编造）')
    return '\n'.join(lines)
