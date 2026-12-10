#!/usr/bin/env python3
"""PARADOX P1 · 平行世界管理器（轻量：Git worktree/sandbox，不盲启完整 VM）。"""
from __future__ import annotations

import json
import re
import shutil
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
WORLDS = ROOT / 'aos' / 'paradox' / 'worlds'
REG = ROOT / 'aos' / 'paradox' / 'registry.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(path)


def _load_reg() -> dict:
    if REG.is_file():
        try:
            return json.loads(REG.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'schema': 'veltrix.paradox.registry/v1', 'worlds': {}, 'updated_at': None}


def _save_reg(doc: dict) -> None:
    doc['updated_at'] = now()
    _write(REG, doc)


def _slug(s: str) -> str:
    s = re.sub(r'[^a-zA-Z0-9\u4e00-\u9fff\-]+', '-', (s or 'world').strip())[:40]
    return s.strip('-') or 'world'


def _parallel_budget() -> dict:
    """根据气门禁决定并行度；资源紧则串行。"""
    try:
        from aos_vitalis_qi import allocate, snapshot
        alloc = allocate()
        p = (snapshot().get('pressure') or {}).get('level')
        if not alloc.get('allow') or p == 'critical':
            return {'max_parallel': 1, 'mode': 'serial', 'pressure': p}
        if p == 'warn':
            return {'max_parallel': 2, 'mode': 'limited', 'pressure': p}
        return {'max_parallel': 3, 'mode': 'parallel', 'pressure': p or 'ok'}
    except Exception:
        return {'max_parallel': 2, 'mode': 'limited', 'pressure': 'unknown'}


def create_world(*, title: str, hypothesis: str, route: str,
                 project_id: str = 'veltrix',
                 budget_units: int = 3,
                 acceptance: list | None = None) -> dict:
    """从一个项目状态派生隔离世界。禁止写生产主线。"""
    if budget_units > 5:
        return {'ok': False, 'error': 'budget_cap', 'max': 5}
    try:
        from aos_liberty_freedom import allow
        if not allow('explore').get('ok') and not allow('org').get('ok'):
            a = allow('discover')
            if not a.get('ok'):
                return {'ok': False, 'error': 'freedom_denied', 'level': a.get('level')}
    except Exception:
        pass

    wid = 'W-' + uuid.uuid4().hex[:10]
    # 默认轻量 sandbox（不 git fetch / 不盲启 VM）；需要完整 worktree 时再显式升级
    sandbox = ROOT / 'aos' / 'paradox' / 'sandboxes' / f'paradox-{wid}'
    if sandbox.exists():
        shutil.rmtree(sandbox, ignore_errors=True)
    sandbox.mkdir(parents=True, exist_ok=True, mode=0o700)
    bridge = Path(__file__).resolve().parent
    for name in ('aos_circuit.py', 'aos_paradox_worlds.py'):
        src = bridge / name
        if src.is_file():
            try:
                shutil.copy2(src, sandbox / name)
            except OSError:
                pass
    (sandbox / 'HYPOTHESIS.md').write_text(
        f'# {title}\n\n假设：{hypothesis}\n路线：{route}\nproject={project_id}\n',
        encoding='utf-8')
    isolation = {
        'ok': True, 'mode': 'sandbox_copy', 'path': str(sandbox),
        'branch': f'paradox/{_slug(title)}/{wid}',
        'note': 'lightweight_default_no_vm_no_fetch',
    }

    if not isolation.get('ok'):
        return {'ok': False, 'error': 'isolation_failed', 'detail': isolation}

    # 确保工作区有假设文件
    wpath = Path(isolation['path'])
    wpath.mkdir(parents=True, exist_ok=True, mode=0o700)
    hyp = wpath / 'PARADOX_WORLD.md'
    hyp.write_text(
        f'# {title}\n\n- id: {wid}\n- hypothesis: {hypothesis}\n'
        f'- route: {route}\n- budget_units: {budget_units}\n'
        f'- production_write: forbidden\n',
        encoding='utf-8',
    )

    world = {
        'schema': 'veltrix.paradox.world/v1',
        'id': wid,
        'title': title[:120],
        'hypothesis': hypothesis[:800],
        'route': route[:400],
        'project_id': project_id,
        'status': 'active',
        'isolation': isolation,
        'budget_units': budget_units,
        'budget_spent': 0,
        'tasks': [],
        'experiments': [],
        'acceptance': acceptance or ['isolated', 'hypothesis_recorded', 'no_prod_write'],
        'results': [],
        'failures': [],
        'created_at': now(),
        'updated_at': now(),
    }
    _write(WORLDS / f'{wid}.json', world)
    reg = _load_reg()
    reg['worlds'][wid] = {
        'title': world['title'], 'status': 'active', 'route': route[:80],
        'path': isolation.get('path'), 'branch': isolation.get('branch'),
    }
    _save_reg(reg)
    return {'ok': True, 'world': world, 'budget': _parallel_budget()}


def create_n_worlds(problem: str, routes: list[str] | None = None, *, n: int = 3) -> dict:
    routes = routes or [
        f'最小改动路线：在现有模块上增量解决「{problem[:60]}」',
        f'重构融合路线：合并相关层以简化「{problem[:60]}」',
        f'非常规路线：不沿用惯例，用替代结构探索「{problem[:60]}」',
    ]
    bud = _parallel_budget()
    # 世界数量不受并行度裁剪；并行度只影响同时执行，资源紧则串行跑
    n = min(n, len(routes))
    created = []
    for i, route in enumerate(routes[:n]):
        r = create_world(
            title=f'世界{i+1}·{_slug(problem)[:20]}',
            hypothesis=f'针对「{problem}」采用：{route}',
            route=route,
            budget_units=2,
        )
        created.append(r)
    return {
        'ok': all(c.get('ok') for c in created),
        'n': len([c for c in created if c.get('ok')]),
        'budget': bud,
        'worlds': created,
        'note': f"轻量隔离；调度={(bud or {}).get('mode')}（max_parallel={(bud or {}).get('max_parallel')}），未盲启完整虚机",
    }


def list_worlds(*, status: str | None = 'active') -> dict:
    reg = _load_reg()
    items = []
    for wid, meta in (reg.get('worlds') or {}).items():
        if status and meta.get('status') != status and status != 'all':
            if status == 'active' and meta.get('status') not in ('active', 'paused'):
                continue
        items.append({'id': wid, **meta})
    return {'ok': True, 'n': len(items), 'worlds': items, 'budget': _parallel_budget()}


def get_world(world_id: str) -> dict:
    p = WORLDS / f'{world_id}.json'
    if not p.is_file():
        return {'ok': False, 'error': 'not_found'}
    return {'ok': True, 'world': json.loads(p.read_text(encoding='utf-8'))}


def record_result(world_id: str, *, kind: str, summary: str, evidence: dict | None = None,
                  success: bool | None = None) -> dict:
    g = get_world(world_id)
    if not g.get('ok'):
        return g
    w = g['world']
    entry = {
        'at': now(), 'kind': kind, 'summary': summary[:800],
        'success': success, 'evidence': evidence or {},
        'note': '禁止文字推演冒充实验；success 仅在有证据时为 True',
    }
    if success is True:
        w.setdefault('results', []).append(entry)
    elif success is False:
        w.setdefault('failures', []).append(entry)
    else:
        w.setdefault('experiments', []).append(entry)
    w['budget_spent'] = int(w.get('budget_spent') or 0) + 1
    w['updated_at'] = now()
    if w['budget_spent'] >= int(w.get('budget_units') or 3):
        w['status'] = 'budget_exhausted'
    _write(WORLDS / f'{world_id}.json', w)
    return {'ok': True, 'world': w}


def close_world(world_id: str, *, reason: str = 'user') -> dict:
    g = get_world(world_id)
    if not g.get('ok'):
        return g
    w = g['world']
    w['status'] = 'closed'
    w['closed_at'] = now()
    w['close_reason'] = reason[:200]
    _write(WORLDS / f'{world_id}.json', w)
    reg = _load_reg()
    if world_id in reg.get('worlds', {}):
        reg['worlds'][world_id]['status'] = 'closed'
        _save_reg(reg)
    return {'ok': True, 'world_id': world_id, 'status': 'closed'}


def close_all(*, reason: str = 'user') -> dict:
    reg = _load_reg()
    closed = []
    for wid, meta in list((reg.get('worlds') or {}).items()):
        if meta.get('status') in ('active', 'paused', 'budget_exhausted'):
            close_world(wid, reason=reason)
            closed.append(wid)
    return {'ok': True, 'closed': closed, 'n': len(closed)}


def summary_zh() -> str:
    lw = list_worlds(status='all')
    active = [w for w in lw.get('worlds') or [] if w.get('status') == 'active']
    lines = ['【平行世界】', f"· 登记：{lw.get('n')} · 活跃：{len(active)}",
             f"· 执行：{(lw.get('budget') or {}).get('mode')}（max_parallel={(lw.get('budget') or {}).get('max_parallel')}）"]
    for w in (lw.get('worlds') or [])[:6]:
        lines.append(f"· {w.get('id')}: {w.get('title')} [{w.get('status')}]")
    if not lw.get('worlds'):
        lines.append('· 尚无世界（可说「给我创造三个不同的发展世界」）')
    return '\n'.join(lines)
