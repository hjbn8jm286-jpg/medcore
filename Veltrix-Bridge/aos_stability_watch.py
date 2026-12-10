#!/usr/bin/env python3
"""GENESIS G14 · 72h / 7d 稳定性观察（禁止提前宣告 PASS）。"""
from __future__ import annotations

import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
WATCH = ROOT / 'aos' / 'genesis' / 'stability'
RECEIPT = ROOT / 'aos' / 'receipts' / 'genesis'


def now() -> datetime:
    return datetime.now(timezone.utc)


def now_iso() -> str:
    return now().isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2, default=str) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def _baseline() -> dict:
    snap = {
        'at': now_iso(),
        'gate': None,
        'telegram_poller': None,
        'matrix': None,
        'projects_slots': None,
    }
    try:
        import resources
        g = resources.gate()
        snap['gate'] = {
            'parallelism': g.get('parallelism'),
            'allow_new_tasks': g.get('allow_new_tasks'),
            'level': g.get('level') or (g.get('state') or {}).get('level'),
        }
    except Exception as e:
        snap['gate'] = {'error': str(e)[:120]}
    try:
        import subprocess
        out = subprocess.check_output(['pgrep', '-fl', 'aos_telegram_poll'], text=True)
        snap['telegram_poller'] = {'running': True, 'line': out.strip().split('\n')[0][:160]}
    except Exception:
        snap['telegram_poller'] = {'running': False}
    # MATRIX：只读已落盘报告，禁止在采样路径触发重跑
    try:
        rep = ROOT / 'aos' / 'receipts' / 'matrix' / 'MATRIX-REPORT.json'
        if rep.is_file():
            doc = json.loads(rep.read_text(encoding='utf-8'))
            c = doc.get('counts') or {}
            snap['matrix'] = {
                'pass_complete': c.get('pass_complete'),
                'fail': c.get('fail'),
                'not_tested': c.get('not_tested'),
                'paths_total': c.get('paths_total'),
                'source': 'MATRIX-REPORT.json',
            }
        else:
            snap['matrix'] = {'error': 'matrix_report_missing'}
    except Exception as e:
        snap['matrix'] = {'error': str(e)[:120]}
    try:
        from aos_projects import can_accept_goal
        import resources
        gate = resources.gate()
        # 采样路径避免 allocate_slots 副作用；只读 can_accept
        snap['projects_slots'] = {
            'veltrix': can_accept_goal('veltrix', gate),
            'gate_parallelism': gate.get('parallelism'),
        }
    except Exception as e:
        snap['projects_slots'] = {'error': str(e)[:120]}
    return snap


def start(*, hours: int = 72, label: str = '72h') -> dict:
    """启动观察窗口。status 永远是 observing，直到到期后由 check 给出 provisional。"""
    hours = max(1, min(int(hours), 24 * 14))
    start_t = now()
    end_t = start_t + timedelta(hours=hours)
    wid = f"W-{label}-{start_t.strftime('%Y%m%dT%H%M%SZ')}"
    doc = {
        'schema': 'veltrix.genesis.stability_watch/v1',
        'id': wid,
        'label': label,
        'hours': hours,
        'started_at': start_t.isoformat(),
        'ends_at': end_t.isoformat(),
        'status': 'observing',
        'verdict': None,
        'note': '禁止在窗口结束前宣告 PASS；到期后仅给 provisional_ok/issues，仍需人工确认长期验收',
        'baseline': _baseline(),
        'samples': [],
        'incidents': [],
    }
    path = WATCH / f'{wid}.json'
    _write(path, doc)
    ACTIVE = WATCH / 'ACTIVE.json'
    # 支持并行窗口：72h 与 7d 可同时观察
    active_doc = {'watches': {}, 'at': now_iso()}
    if ACTIVE.is_file():
        try:
            prev = json.loads(ACTIVE.read_text(encoding='utf-8'))
            active_doc['watches'] = dict(prev.get('watches') or {})
            if prev.get('active_id') and prev.get('path'):
                active_doc['watches'].setdefault(prev['active_id'], prev.get('path'))
        except Exception:
            pass
    active_doc['watches'][wid] = str(path)
    active_doc['active_id'] = wid  # 最近启动的作为默认展示
    active_doc['path'] = str(path)
    _write(ACTIVE, active_doc)
    RECEIPT.mkdir(parents=True, exist_ok=True, mode=0o700)
    _write(RECEIPT / f'stability-start-{wid}.json', {
        'at': now_iso(), 'watch_id': wid, 'ends_at': doc['ends_at'],
        'status': 'observing', 'premature_pass_forbidden': True,
    })
    return {'ok': True, 'watch': doc, 'path': str(path)}


def _load_active() -> dict | None:
    active = WATCH / 'ACTIVE.json'
    if not active.is_file():
        return None
    try:
        meta = json.loads(active.read_text(encoding='utf-8'))
        path = Path(meta.get('path') or '')
        if path.is_file():
            return json.loads(path.read_text(encoding='utf-8'))
    except Exception:
        return None
    return None


def _active_paths() -> list[Path]:
    active = WATCH / 'ACTIVE.json'
    paths: list[Path] = []
    if not active.is_file():
        return paths
    try:
        meta = json.loads(active.read_text(encoding='utf-8'))
    except Exception:
        return paths
    seen = set()
    for p in list((meta.get('watches') or {}).values()) + ([meta.get('path')] if meta.get('path') else []):
        if not p or p in seen:
            continue
        seen.add(p)
        pp = Path(p)
        if pp.is_file():
            paths.append(pp)
    return paths


def _sample_doc(doc: dict, point: dict | None = None) -> dict:
    """对单个 watch 文档采样；未到期强制 observing，禁止 PASS。"""
    point = point or _baseline()
    doc.setdefault('samples', []).append(point)
    doc['samples'] = doc['samples'][-200:]
    doc['last_sample_at'] = now_iso()
    # 事故：同 kind 连续重复不刷屏（状态翻转才记账）
    def _note_incident(kind: str) -> None:
        incs = doc.setdefault('incidents', [])
        if incs and incs[-1].get('kind') == kind:
            incs[-1]['last_seen'] = now_iso()
            incs[-1]['count'] = int(incs[-1].get('count') or 1) + 1
            return
        incs.append({'at': now_iso(), 'kind': kind, 'count': 1})

    if not (point.get('telegram_poller') or {}).get('running'):
        _note_incident('telegram_poller_down')
    if (point.get('gate') or {}).get('allow_new_tasks') is False:
        _note_incident('gate_blocked_new_tasks')
    ends = datetime.fromisoformat(doc['ends_at'])
    if now() < ends:
        doc['status'] = 'observing'
        doc['verdict'] = None  # 硬禁提前 PASS
    else:
        incidents = doc.get('incidents') or []
        doc['status'] = 'window_closed'
        doc['verdict'] = 'provisional_ok' if not incidents else 'provisional_issues'
        doc['verdict_note'] = (
            '窗口已结束；这是 provisional 结论，不是 G14/P6 长期验收 PASS。'
        )
    path = WATCH / f"{doc['id']}.json"
    _write(path, doc)
    return {
        'ok': True, 'watch_id': doc['id'], 'status': doc['status'],
        'verdict': doc.get('verdict'), 'sample': point,
        'incidents_n': len(doc.get('incidents') or []),
        'samples_n': len(doc.get('samples') or []),
    }


def sample() -> dict:
    """采样默认活动观察（兼容旧调用）。"""
    doc = _load_active()
    if not doc:
        return {'ok': False, 'error': 'no_active_watch'}
    return _sample_doc(doc)


def sample_all() -> dict:
    """对 ACTIVE 中全部窗口（72h+7d）各采一次。"""
    paths = _active_paths()
    if not paths:
        return {'ok': False, 'error': 'no_active_watch', 'n': 0, 'results': []}
    point = _baseline()  # 同一时刻共享基线，避免重复昂贵探测
    results = []
    for p in paths:
        try:
            doc = json.loads(p.read_text(encoding='utf-8'))
        except Exception as e:
            results.append({'ok': False, 'path': str(p), 'error': str(e)[:120]})
            continue
        results.append(_sample_doc(doc, point))
    return {'ok': True, 'n': len(results), 'at': now_iso(), 'results': results}


def status_zh() -> str:
    active = WATCH / 'ACTIVE.json'
    docs = []
    if active.is_file():
        try:
            meta = json.loads(active.read_text(encoding='utf-8'))
            paths = list((meta.get('watches') or {}).values())
            if meta.get('path') and meta['path'] not in paths:
                paths.append(meta['path'])
            for p in paths:
                pp = Path(p)
                if pp.is_file():
                    docs.append(json.loads(pp.read_text(encoding='utf-8')))
        except Exception:
            pass
    if not docs:
        doc = _load_active()
        docs = [doc] if doc else []
    if not docs:
        return '当前没有进行中的稳定性观察。可说「启动72小时观察」。'
    lines = ['【稳定性观察】（禁止未到期宣告 PASS）', '']
    for doc in docs:
        ends = datetime.fromisoformat(doc['ends_at'])
        hours_left = max(0, (ends - now()).total_seconds() / 3600)
        lines.append(
            f"· {doc.get('id')} · {doc.get('status')} · "
            f"{doc.get('hours')}h 剩余≈{hours_left:.1f}h · "
            f"采样{len(doc.get('samples') or [])} · 事故{len(doc.get('incidents') or [])}"
            + (f" · 结论={doc.get('verdict')}" if doc.get('verdict') else '')
        )
    return '\n'.join(lines)


def handle_nl(text: str) -> dict | None:
    import re
    t = (text or '').strip()
    if not t:
        return None
    if re.search(r'(启动\s*72\s*小时|开始\s*72h|72小时观察|启动稳定性观察)', t, re.I):
        r = start(hours=72, label='72h')
        return {
            'ok': True, 'intent': 'stability',
            'reply': (
                f"已启动 72 小时稳定性观察 {r['watch']['id']}\n"
                f"结束于 {r['watch']['ends_at']}\n"
                f"在此之前系统不会宣告 PASS。可随时说「稳定性观察状态」查看。"
            ),
            'result': r,
        }
    if re.search(r'(启动\s*7\s*天|7天观察|七日观察)', t, re.I):
        r = start(hours=24 * 7, label='7d')
        return {
            'ok': True, 'intent': 'stability',
            'reply': (
                f"已启动 7 天生产力观察 {r['watch']['id']}\n"
                f"结束于 {r['watch']['ends_at']}\n"
                f"未到期不得 PASS。"
            ),
            'result': r,
        }
    if re.search(r'(稳定性观察状态|观察进度|72h\s*状态|7d\s*状态|采样稳定性)', t, re.I):
        s = sample_all()  # 双窗口一并采样
        poller = None
        for r in (s.get('results') or []):
            poller = ((r.get('sample') or {}).get('telegram_poller') or {}).get('running')
            if poller is not None:
                break
        return {
            'ok': True, 'intent': 'stability',
            'reply': status_zh() + f"\n本次双窗采样 n={s.get('n')} · poller={poller}",
            'result': s,
        }
    return None
