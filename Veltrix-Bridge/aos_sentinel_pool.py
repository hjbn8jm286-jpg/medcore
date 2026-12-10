#!/usr/bin/env python3
"""SENTINEL S2 · 候选任务池、价值评分、查重、拒绝记忆。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
POOL = ROOT / 'aos' / 'sentinel' / 'pool.json'
REJECT = ROOT / 'aos' / 'sentinel' / 'rejected.json'

STATUSES = (
    'new', 'analyzing', 'dedupe', 'scoring', 'suggest_exec', 'auto_approved',
    'await_user', 'queued', 'done', 'rejected', 'shelved', 'expired',
)


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass


def load() -> dict:
    if POOL.is_file():
        return json.loads(POOL.read_text(encoding='utf-8'))
    return {'schema': 'veltrix.sentinel.pool/v1', 'tasks': {}, 'updated_at': None}


def load_rejected() -> dict:
    if REJECT.is_file():
        return json.loads(REJECT.read_text(encoding='utf-8'))
    return {'fingerprints': {}, 'updated_at': None}


def score_task(item: dict) -> dict:
    """动态价值分（整数，非虚构%）。"""
    title = (item.get('title') or '').lower()
    cat = item.get('category') or ''
    risk = (item.get('risk') or 'low').lower()
    score = 5
    reasons = []
    if cat == 'infra' and '压力' in title:
        score += 4
        reasons.append('resource_pressure')
    if 'handoff' in (item.get('fingerprint') or '') or '接手' in title:
        score += 5
        reasons.append('handoff_continuity')
    if cat == 'software':
        score += 3
        reasons.append('software_backlog')
    if cat == 'knowledge':
        score += 2
        reasons.append('capability_utilization')
    if risk in ('high', 'hard'):
        score -= 3
        reasons.append('high_risk_penalty')
    if item.get('need_user_approve'):
        score -= 1
    # cost heuristic
    cost = 2 if '低' in str(item.get('resources') or '') else 4
    value = max(1, score)
    return {'value': value, 'cost': cost, 'net': value - cost // 2, 'reasons': reasons}


def ingest(findings: list, opportunities: list) -> dict:
    pool = load()
    rejected = load_rejected()
    added = []
    blocked = []

    candidates = []
    for f in findings or []:
        candidates.append({
            'kind': 'finding',
            'title': f.get('title'),
            'category': f.get('category'),
            'fingerprint': f.get('fingerprint'),
            'evidence': f.get('evidence'),
            'source': f.get('source'),
            'risk': 'low' if f.get('category') != 'infra' else 'mid',
            'need_user_approve': False,
            'resources': '低-中',
        })
    for o in opportunities or []:
        candidates.append({
            'kind': 'opportunity',
            'title': o.get('title'),
            'category': 'opportunity',
            'fingerprint': o.get('fingerprint'),
            'evidence': o.get('basis'),
            'source': 'opportunity',
            'risk': o.get('risk') or 'low',
            'need_user_approve': bool(o.get('need_user_approve')),
            'resources': o.get('resources'),
            'why': o.get('why_worth'),
        })

    for c in candidates:
        fp = c.get('fingerprint') or c.get('title')
        if not fp:
            continue
        # rejected without new evidence
        if fp in rejected.get('fingerprints', {}):
            blocked.append({'fp': fp, 'reason': 'user_rejected_no_new_evidence'})
            continue
        # existing same fingerprint
        existing = next((t for t in pool['tasks'].values() if t.get('fingerprint') == fp
                         and t.get('status') not in ('done', 'rejected', 'expired')), None)
        if existing:
            blocked.append({'fp': fp, 'reason': 'duplicate_active', 'id': existing['id']})
            continue
        # anti-dupe feature check for software-ish
        try:
            from aos_nexus_features import anti_duplication_gate
            g = anti_duplication_gate('veltrix-aos', c.get('title') or '')
            if g.get('decision') == 'reuse' and c.get('kind') == 'opportunity' and '复用' not in (c.get('title') or ''):
                # if suggesting to build something that exists as exact feature name collision
                if '实现' in (c.get('title') or '') or '开发' in (c.get('title') or ''):
                    blocked.append({'fp': fp, 'reason': 'feature_exists', 'gate': g.get('reason')})
                    continue
        except Exception:
            pass

        sc = score_task(c)
        tid = 'ST-' + uuid.uuid4().hex[:10]
        task = {
            'id': tid,
            'fingerprint': fp,
            'title': c.get('title'),
            'category': c.get('category'),
            'kind': c.get('kind'),
            'source': c.get('source'),
            'evidence': c.get('evidence'),
            'why': c.get('why'),
            'risk': c.get('risk') or 'low',
            'need_user_approve': c.get('need_user_approve'),
            'resources': c.get('resources'),
            'score': sc,
            'status': 'scoring',
            'discovered_at': now(),
            'discoverer': 'sentinel',
            'auth_source': 'charter_mid_low' if not c.get('need_user_approve') else 'needs_single_approve',
            'plan': None,
            'executor': None,
            'node': None,
            'cost_actual': {},
            'result': None,
            'report_status': 'pending',
            'user_feedback': None,
        }
        # status progression
        if task['need_user_approve'] or task['risk'] in ('high', 'hard'):
            task['status'] = 'await_user'
            # 高风险：立刻生成正式票字段（消息层补全）；合成标记隔离
            if c.get('synthetic'):
                task['synthetic'] = True
                task['channel'] = 'test'
            else:
                try:
                    import aos_approval
                    tk = aos_approval.ensure_ticket_for_sentinel_task(task, channel='prod')
                    if tk.get('ok'):
                        task['approval_ticket'] = tk['id']
                        task['reason'] = tk.get('reason')
                        task['impact'] = tk.get('impact')
                        task['rollback'] = tk.get('rollback')
                        task['operation'] = tk.get('operation')
                    else:
                        task['ticket_error'] = tk.get('missing') or tk.get('error')
                except Exception as exc:  # noqa: BLE001
                    task['ticket_error'] = str(exc)[:160]
        elif sc['net'] >= 3 and task['risk'] in ('low', 'mid'):
            task['status'] = 'auto_approved'
        else:
            task['status'] = 'suggest_exec'
        pool['tasks'][tid] = task
        added.append(tid)

    pool['updated_at'] = now()
    _write(POOL, pool)
    return {'ok': True, 'added': added, 'blocked': blocked, 'pool_size': len(pool['tasks'])}


def list_tasks(*, status: str | None = None, limit: int = 50) -> dict:
    pool = load()
    rows = list(pool.get('tasks', {}).values())
    if status:
        rows = [t for t in rows if t.get('status') == status]
    rows.sort(key=lambda t: -((t.get('score') or {}).get('net') or 0))
    return {'ok': True, 'n': len(rows[:limit]), 'tasks': rows[:limit]}


def update_status(task_id: str, status: str, **fields) -> dict:
    pool = load()
    t = pool['tasks'].get(task_id)
    if not t:
        return {'ok': False, 'error': 'not_found'}
    if status not in STATUSES:
        return {'ok': False, 'error': 'bad_status'}
    t['status'] = status
    t['updated_at'] = now()
    for k, v in fields.items():
        t[k] = v
    if status == 'rejected':
        rej = load_rejected()
        rej['fingerprints'][t['fingerprint']] = {'at': now(), 'task_id': task_id, 'reason': fields.get('user_feedback')}
        rej['updated_at'] = now()
        _write(REJECT, rej)
    pool['updated_at'] = now()
    _write(POOL, pool)
    return {'ok': True, 'task': t}


def top_auto_executable(limit: int = 3) -> list:
    return list_tasks(status='auto_approved', limit=limit).get('tasks') or []
