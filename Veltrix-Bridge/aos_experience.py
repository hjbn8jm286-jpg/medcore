#!/usr/bin/env python3
"""夜行 E4 · 真实执行经验库（分桶 + 故障指纹 + 受控探索）。

禁止虚构成功；禁止修改最高安全策略（HARD_RISK / policy）。
调度参数仅可在授权范围内微调（探索率、最低样本门槛）。
"""
from __future__ import annotations

import hashlib
import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
EXP = ROOT / 'aos' / 'experience'
STORE = EXP / 'store.json'
SCHEDULE = EXP / 'schedule_versions.json'

DEFAULT_POLICY = {
    'explore_epsilon': 0.15,          # 受控探索率
    'min_samples_before_penalize': 5,  # 少样本不重罚
    'workflow_promote_min_ok': 3,      # 工作流入库最少成功次数
    'max_entries_per_bucket': 200,
    'note': '不可由此改 HARD_RISK / preapproved / 审批机制',
}


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _load_store() -> dict:
    if STORE.is_file():
        try:
            return json.loads(STORE.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {
        'schema': 'veltrix.aos.experience/v1',
        'policy': dict(DEFAULT_POLICY),
        'success': [],
        'failure': [],
        'fault_fingerprints': {},
        'workflows': {},
        'ai_eval': {},
        'node_eval': {},
        'updated_at': None,
    }


def _save_store(doc: dict) -> None:
    EXP.mkdir(parents=True, exist_ok=True, mode=0o700)
    doc['updated_at'] = now()
    tmp = STORE.with_suffix('.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(STORE)
    try:
        STORE.chmod(0o600)
    except OSError:
        pass


def load_policy() -> dict:
    store = _load_store()
    pol = dict(DEFAULT_POLICY)
    pol.update(store.get('policy') or {})
    # 安全夹紧：探索率不得超过 0.35
    pol['explore_epsilon'] = max(0.0, min(0.35, float(pol.get('explore_epsilon', 0.15))))
    pol['min_samples_before_penalize'] = max(1, int(pol.get('min_samples_before_penalize', 5)))
    return pol


def update_schedule_params(*, explore_epsilon: float | None = None,
                           min_samples: int | None = None, note: str = '') -> dict:
    """授权范围内调整调度参数；写版本库。不碰安全策略。"""
    store = _load_store()
    pol = load_policy()
    before = dict(pol)
    if explore_epsilon is not None:
        pol['explore_epsilon'] = max(0.0, min(0.35, float(explore_epsilon)))
    if min_samples is not None:
        pol['min_samples_before_penalize'] = max(1, int(min_samples))
    store['policy'] = pol
    _save_store(store)
    ver = {
        'id': uuid.uuid4().hex[:12],
        'at': now(),
        'before': before,
        'after': pol,
        'note': note or 'nightwalk-e4 schedule tweak',
        'forbidden': 'did_not_touch_HARD_RISK_or_approval',
    }
    rows = []
    if SCHEDULE.is_file():
        try:
            rows = json.loads(SCHEDULE.read_text(encoding='utf-8')).get('versions') or []
        except (OSError, ValueError):
            rows = []
    rows.append(ver)
    SCHEDULE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    SCHEDULE.write_text(json.dumps({'versions': rows[-100:]}, ensure_ascii=False, indent=2) + '\n',
                        encoding='utf-8')
    return ver


def fault_fingerprint(error: str | None, step: dict | None = None) -> str:
    raw = '%s|%s|%s' % (
        (error or '')[:160].lower(),
        (step or {}).get('intent') or '',
        (step or {}).get('node') or '',
    )
    raw = re.sub(r'\s+', ' ', raw)
    # 归一常见瞬态
    raw = re.sub(r'0x[0-9a-f]+', 'HEX', raw)
    raw = re.sub(r'\d{5,}', 'N', raw)
    return hashlib.sha1(raw.encode('utf-8')).hexdigest()[:16]


def _trim(bucket: list, limit: int) -> list:
    return bucket[-limit:]


def analyze_goal(doc: dict) -> dict:
    """任务结束后自动分析并写入经验库（仅基于 doc 内真实证据）。"""
    store = _load_store()
    pol = load_policy()
    limit = int(pol.get('max_entries_per_bucket') or 200)
    status = doc.get('status')
    ok = status == 'completed'
    objective = doc.get('objective') or ''
    domains = doc.get('domains') or []
    mode = (doc.get('mode') or {}).get('mode')
    ai_sel = doc.get('ai_selection') or {}
    results = doc.get('results') or []
    steps = doc.get('steps') or []
    failed_steps = [s for s in steps if s.get('status') == 'failed']
    skipped = [s for s in steps if str(s.get('status') or '').startswith('skipped')]

    why_ai = {
        'chosen': ai_sel.get('chosen'),
        'task_type': ai_sel.get('task_type') or doc.get('ai_task_type'),
        'explore': ai_sel.get('explore'),
        'session_budget': ai_sel.get('session_budget'),
        'collaboration': ai_sel.get('collaboration') or doc.get('ai_collaboration'),
        'reason': 'capability_match' if not ai_sel.get('explore') else 'controlled_exploration',
    }
    node_choices = []
    for s in steps:
        if s.get('node'):
            node_choices.append({
                'step': s.get('key'),
                'node': s.get('node'),
                'node_task_type': s.get('node_task_type'),
                'match': s.get('node_match'),
            })
    why_mode = {
        'mode': mode,
        'reasons': (doc.get('mode') or {}).get('reasons'),
    }
    plan_ok = bool(doc.get('plan_tree')) and status in ('completed', 'failed', 'awaiting_approval')
    repeat_hint = None
    # 简单重复劳动：同 objective 前缀已有 success
    obj_key = re.sub(r'\s+', ' ', objective.strip().lower())[:80]
    for row in reversed(store.get('success') or []):
        if (row.get('objective_key') or '') == obj_key:
            repeat_hint = 'similar_success_exists:' + str(row.get('id'))
            break

    entry = {
        'id': uuid.uuid4().hex[:12],
        'at': now(),
        'goal_id': doc.get('id'),
        'objective': objective[:240],
        'objective_key': obj_key,
        'domains': domains,
        'status': status,
        'ok': ok,
        'why_ai': why_ai,
        'why_nodes': node_choices[:12],
        'why_mode': why_mode,
        'plan_present': plan_ok,
        'plan_reasonable': plan_ok and not (ok is False and len(failed_steps) == len(steps) and steps),
        'failed_steps': [{'key': s.get('key'), 'node': s.get('node'), 'ai': s.get('ai')} for s in failed_steps[:8]],
        'skipped': len(skipped),
        'results_n': len(results),
        'replan_n': len(doc.get('replan_log') or []),
        'lower_cost_hint': 'prefer_domain_pack_then_skip_ai' if doc.get('domain_pack', {}).get('ok') else None,
        'repeat_hint': repeat_hint,
        'evidence': 'goal_doc_only',
    }

    fingerprints = []
    for r in results:
        out = r.get('out') or {}
        if out.get('ok') is False or r.get('step') and any(
                s.get('key') == r.get('step') and s.get('status') == 'failed' for s in steps):
            err = out.get('error') or doc.get('error') or 'step_failed'
            fp = fault_fingerprint(str(err), {'intent': r.get('step'), 'node': out.get('node')})
            fingerprints.append(fp)
            bucket = store.setdefault('fault_fingerprints', {})
            cell = bucket.setdefault(fp, {'count': 0, 'last_at': None, 'samples': []})
            cell['count'] += 1
            cell['last_at'] = now()
            cell['samples'] = (cell.get('samples') or [])[-4:] + [{
                'goal_id': doc.get('id'), 'error': str(err)[:160], 'at': now(),
            }]

    if ok:
        store.setdefault('success', []).append(entry)
        store['success'] = _trim(store['success'], limit)
        # 可复用工作流：同 domains 成功累计
        wf_key = 'wf:' + '+'.join(domains or ['general'])
        wf = store.setdefault('workflows', {}).setdefault(wf_key, {
            'key': wf_key, 'ok': 0, 'fail': 0, 'promoted': False, 'last_objective': None,
        })
        wf['ok'] += 1
        wf['last_objective'] = objective[:120]
        if wf['ok'] >= int(pol.get('workflow_promote_min_ok') or 3) and not wf.get('promoted'):
            wf['promoted'] = True
            wf['promoted_at'] = now()
            wf['note'] = 'auto-promoted_after_repeated_success_evidence'
    else:
        entry['fingerprints'] = fingerprints
        store.setdefault('failure', []).append(entry)
        store['failure'] = _trim(store['failure'], limit)
        wf_key = 'wf:' + '+'.join(domains or ['general'])
        wf = store.setdefault('workflows', {}).setdefault(wf_key, {
            'key': wf_key, 'ok': 0, 'fail': 0, 'promoted': False,
        })
        wf['fail'] = wf.get('fail', 0) + 1

    # AI / 节点评估快照（计数，非虚构）
    aid = why_ai.get('chosen')
    if aid:
        ae = store.setdefault('ai_eval', {}).setdefault(aid, {'ok': 0, 'fail': 0})
        ae['ok' if ok else 'fail'] += 1
    for nc in node_choices:
        nid = nc.get('node')
        if not nid:
            continue
        ne = store.setdefault('node_eval', {}).setdefault(nid, {'ok': 0, 'fail': 0})
        # 粗粒度：整目标成败记到参与节点
        ne['ok' if ok else 'fail'] += 1

    store['policy'] = pol
    _save_store(store)
    return {
        'ok': True,
        'entry_id': entry['id'],
        'bucket': 'success' if ok else 'failure',
        'fingerprints': fingerprints,
        'workflow_key': 'wf:' + '+'.join(domains or ['general']),
        'repeat_hint': repeat_hint,
        'policy': pol,
    }


def promote_skills(*, min_ok: int | None = None) -> dict:
    """G6/G7：把反复成功的事件/工作流沉淀为可复用技能（不发明未验证能力）。"""
    store = _load_store()
    pol = load_policy()
    need = int(min_ok if min_ok is not None else pol.get('workflow_promote_min_ok') or 3)
    skills = store.setdefault('skills', {})
    promoted = []
    for key, row in (store.get('workflows') or {}).items():
        ok_n = int((row or {}).get('ok_n') or 0)
        if ok_n < need:
            continue
        if key in skills and skills[key].get('status') == 'verified':
            continue
        skills[key] = {
            'key': key,
            'status': 'verified',
            'ok_n': ok_n,
            'promoted_at': now(),
            'last_summary': (row or {}).get('last_summary'),
            'reuse': True,
            'note': '经重复成功验证；其他 AI 可复用，禁止重复开发同键技能',
        }
        promoted.append(key)
    store['skills'] = skills
    _save_store(store)
    return {'ok': True, 'promoted': promoted, 'skills_n': len(skills), 'min_ok': need}


def scan_same_class_faults() -> dict:
    """G9：同 fingerprint 复发 → 标记需根因修复（不自动瞎重试）。"""
    store = _load_store()
    fps = store.get('fault_fingerprints') or {}
    recurring = []
    for fp, meta in fps.items():
        count = int((meta or {}).get('count') or 0)
        if count >= 2:
            recurring.append({
                'fingerprint': fp,
                'count': count,
                'last_at': (meta or {}).get('last_at'),
                'sample': (meta or {}).get('sample') or (meta or {}).get('error'),
                'action': 'root_cause_fix_required',
            })
    recurring.sort(key=lambda x: -x['count'])
    # 写回 pending 扫描状态
    store['fault_scan'] = {
        'at': now(),
        'recurring_n': len(recurring),
        'top': recurring[:20],
    }
    _save_store(store)
    try:
        from aos_genesis import record_fault
        if recurring:
            top = recurring[0]
            record_fault(
                title=f"复发故障指纹 {top['fingerprint']}",
                root_cause=f"同因复发 {top['count']} 次；需根因修复而非重试",
                fix='pending_human_or_targeted_patch',
                regression='add_accept_for_fingerprint',
                modules=['aos_experience'],
            )
    except Exception:
        pass
    return {'ok': True, 'recurring_n': len(recurring), 'recurring': recurring[:20]}


def record_event(*, kind: str, ok: bool, summary: str,
                 meta: dict | None = None) -> dict:
    """轻量事件入经验库（非 Goal 全量分析）；低价值日志会被桶上限裁剪。"""
    store = _load_store()
    pol = load_policy()
    limit = int(pol.get('max_entries_per_bucket') or 200)
    entry = {
        'id': uuid.uuid4().hex[:12],
        'at': now(),
        'kind': kind,
        'ok': bool(ok),
        'summary': (summary or '')[:240],
        'meta': meta or {},
        'evidence': 'event_hook',
    }
    bucket = 'success' if ok else 'failure'
    store.setdefault(bucket, []).append(entry)
    store[bucket] = _trim(store[bucket], limit)
    # 可复用技能提示：同类成功≥2 记 workflow 轻量键
    if ok and kind:
        wf_key = f'evt:{kind}'
        wf = store.setdefault('workflows', {})
        row = wf.get(wf_key) or {'key': wf_key, 'ok_n': 0, 'fail_n': 0, 'last_at': None}
        row['ok_n'] = int(row.get('ok_n') or 0) + 1
        row['last_at'] = now()
        row['last_summary'] = entry['summary']
        wf[wf_key] = row
    _save_store(store)
    return {'ok': True, 'entry_id': entry['id'], 'bucket': bucket}


def should_explore(kind: str = 'ai') -> bool:
    """受控探索：按 epsilon 抛硬币；少样本保护由调用方结合 min_samples 使用。"""
    import random
    pol = load_policy()
    return random.random() < float(pol.get('explore_epsilon') or 0.15)


def snapshot() -> dict:
    store = _load_store()
    return {
        'schema': store.get('schema'),
        'policy': load_policy(),
        'counts': {
            'success': len(store.get('success') or []),
            'failure': len(store.get('failure') or []),
            'fault_fingerprints': len(store.get('fault_fingerprints') or {}),
            'workflows': len(store.get('workflows') or {}),
        },
        'workflows': store.get('workflows') or {},
        'ai_eval': store.get('ai_eval') or {},
        'node_eval': store.get('node_eval') or {},
        'updated_at': store.get('updated_at'),
    }


if __name__ == '__main__':
    print(json.dumps(snapshot(), ensure_ascii=False, indent=2))
