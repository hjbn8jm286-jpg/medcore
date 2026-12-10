#!/usr/bin/env python3
"""VELTRIX · 预算指挥（区分六类限制；修复僵尸席位；等待队列）。

重要：历史错误码 project_budget_exhausted 多半是「项目并发目标席位」耗尽，
不是 AI 服务商额度、也不是真钱。本模块强制分类并给出中文说明。
"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone, timedelta
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
WAIT = ROOT / 'aos' / 'projects' / 'wait_queue.jsonl'
LEDGER = ROOT / 'aos' / 'projects' / 'budget_ledger.json'
GOALS = ROOT / 'aos' / 'goals'
RECEIPT = ROOT / 'aos' / 'receipts' / 'budget'

LIMIT_TYPES = (
    'project_parallel_slots',   # VELTRIX 内部并发目标席位
    'provider_quota',           # AI 服务商真实调用额度
    'token_limit',              # Token 消耗限制
    'task_concurrency',         # 任务并发（gate parallelism）
    'hardware_pressure',        # 电脑硬件资源
    'cash_spend',               # 实际资金支出
)


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2, default=str) + '\n', encoding='utf-8')
    tmp.replace(path)


def classify_block(error: str | None, *, slot: dict | None = None, gate: dict | None = None) -> dict:
    err = (error or '')
    if err in ('project_budget_exhausted', 'project_budget_or_gate', 'parallel_slots_full') or (
            slot and not slot.get('ok')):
        return {
            'limit_type': 'project_parallel_slots',
            'code': 'parallel_slots_full',
            'zh_name': 'VELTRIX 内部项目并发席位',
            'not': ['AI服务商额度', '真钱', 'Token包月额度'],
        }
    if gate and not gate.get('allow_new_tasks', True):
        return {
            'limit_type': 'hardware_pressure' if (gate.get('state') or {}).get('pressure') else 'task_concurrency',
            'code': 'gate_blocked',
            'zh_name': '资源门禁/硬件压力或并发闸',
            'not': ['项目真钱预算'],
        }
    if 'token' in err.lower():
        return {'limit_type': 'token_limit', 'code': err, 'zh_name': 'Token 消耗限制', 'not': []}
    if 'quota' in err.lower() or 'rate' in err.lower():
        return {'limit_type': 'provider_quota', 'code': err, 'zh_name': 'AI 服务商调用额度', 'not': []}
    if 'cash' in err.lower() or 'spend' in err.lower():
        return {'limit_type': 'cash_spend', 'code': err, 'zh_name': '实际资金支出限制', 'not': []}
    return {'limit_type': 'project_parallel_slots', 'code': err or 'unknown', 'zh_name': '内部限制', 'not': []}


def reconcile_stale_slots(*, max_age_hours: float = 6.0) -> dict:
    """释放僵尸 running 席位：目标文件已终态/审批挂起过久/无文件且过期。"""
    import aos_projects
    doc = aos_projects.load_registry()
    cutoff = datetime.now(timezone.utc) - timedelta(hours=max_age_hours)
    released = []
    for pid, proj in (doc.get('projects') or {}).items():
        for g in proj.get('goals_queue') or []:
            if g.get('state') != 'running':
                continue
            gid = g.get('goal_id') or ''
            at = g.get('at') or ''
            try:
                ts = datetime.fromisoformat(at.replace('Z', '+00:00'))
            except Exception:
                ts = cutoff - timedelta(hours=1)
            gf = GOALS / f'{gid}.json'
            status = None
            if gf.is_file():
                try:
                    status = (json.loads(gf.read_text(encoding='utf-8')) or {}).get('status')
                except Exception:
                    status = None
            # 终态或非执行态 → 释放
            terminal = status in (
                'completed', 'failed', 'cancelled', 'rejected', 'done', 'error')
            hanging = status in ('awaiting_approval', 'ready', 'blocked_approval', 'planned') and ts < cutoff
            orphan = (not gf.is_file()) and ts < cutoff
            if terminal or hanging or orphan or ts < cutoff:
                new_state = 'completed' if status == 'completed' else (
                    'awaiting_approval_parked' if status == 'awaiting_approval' else 'released_stale')
                if terminal and status == 'failed':
                    new_state = 'failed'
                g['state'] = new_state if new_state != 'awaiting_approval_parked' else 'parked'
                g['finished_at'] = now()
                g['release_reason'] = {
                    'status': status, 'terminal': terminal, 'hanging': hanging,
                    'orphan': orphan, 'age_hours': max_age_hours,
                }
                released.append({'project_id': pid, 'goal_id': gid, 'status': status, 'to': g['state']})
                stats = proj.setdefault('stats', {'submitted': 0, 'completed': 0, 'failed': 0})
                if g['state'] in ('completed',):
                    stats['completed'] = stats.get('completed', 0) + 1
                elif g['state'] in ('failed', 'released_stale', 'parked'):
                    stats['failed'] = stats.get('failed', 0) + 1
    if released:
        aos_projects.save_registry(doc)
        _append_ledger('reconcile_release', {'released': released})
    return {'ok': True, 'released_n': len(released), 'released': released, 'at': now()}


def _append_ledger(event: str, detail: dict) -> None:
    LEDGER.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    doc = {'schema': 'veltrix.budget.ledger/v1', 'events': []}
    if LEDGER.is_file():
        try:
            doc = json.loads(LEDGER.read_text(encoding='utf-8'))
        except Exception:
            pass
    doc.setdefault('events', []).append({'at': now(), 'event': event, **detail})
    doc['events'] = doc['events'][-200:]
    doc['updated_at'] = now()
    _write(LEDGER, doc)


def snapshot() -> dict:
    """真实预算/席位可视化快照（六类分开）。"""
    import aos_projects
    import resources
    gate = resources.gate()
    # 先对账
    recon = reconcile_stale_slots()
    alloc = aos_projects.allocate_slots(gate)
    projects = []
    for p in aos_projects.list_projects():
        pid = p['id']
        slot = aos_projects.can_accept_goal(pid, gate)
        proj = aos_projects.get_project(pid) or {}
        q = proj.get('goals_queue') or []
        running = [g for g in q if g.get('state') == 'running']
        parked = [g for g in q if g.get('state') in ('parked', 'awaiting_approval_parked')]
        budget = proj.get('budget') or {}
        projects.append({
            'id': pid,
            'name': p.get('name'),
            'limit_type': 'project_parallel_slots',
            'unit': 'parallel_goal_slots',
            'cap_config': budget.get('max_parallel_goals'),
            'allocated_slots': slot.get('slots'),
            'active_running': slot.get('active'),
            'remaining_slots': max(0, int(slot.get('slots') or 0) - int(slot.get('active') or 0)),
            'can_accept': slot.get('ok'),
            'queue_len': len(q),
            'running': [{'goal_id': g.get('goal_id'), 'objective': g.get('objective'), 'at': g.get('at')} for g in running],
            'parked_n': len(parked),
            'stats': p.get('stats'),
            'reset_cycle': '席位在目标 finish/reconcile 时释放；无自然日重置',
            'config_source': 'aos_projects.SEED.budget.max_parallel_goals + resources.gate.parallelism',
        })
    # 其他限制只读探测
    provider = {'limit_type': 'provider_quota', 'status': 'not_aggregated_here',
                'note': '服务商额度需看各 AI 适配器；本门禁未把它记为 project_budget'}
    tokens = {'limit_type': 'token_limit', 'status': 'not_enforced_as_project_budget'}
    cash = {'limit_type': 'cash_spend', 'status': 'not_used_in_goal_accept'}
    hardware = {
        'limit_type': 'hardware_pressure',
        'gate_allow_new_tasks': gate.get('allow_new_tasks'),
        'parallelism': gate.get('parallelism'),
        'pause_non_urgent': gate.get('pause_non_urgent'),
        'state': gate.get('state'),
    }
    wait = list_wait_queue(limit=20)
    return {
        'schema': 'veltrix.budget.snapshot/v1',
        'at': now(),
        'reconcile': recon,
        'project_parallel_slots': {
            'total_allocated': alloc.get('total'),
            'by_project': alloc.get('by_project'),
            'gate_parallelism': alloc.get('gate_parallelism'),
            'projects': projects,
            'unit': 'parallel_goal_slots',
            'misnamed_legacy_error': 'project_budget_exhausted',
        },
        'task_concurrency': hardware,
        'provider_quota': provider,
        'token_limit': tokens,
        'cash_spend': cash,
        'wait_queue': wait,
    }


def enqueue_wait(*, objective: str, project_id: str, chat_id: str | int | None = None,
                 source: str = 'telegram', understanding: dict | None = None) -> dict:
    WAIT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    wid = 'WQ-' + uuid.uuid4().hex[:10]
    row = {
        'id': wid, 'at': now(), 'objective': (objective or '')[:500],
        'project_id': project_id, 'chat_id': str(chat_id) if chat_id is not None else None,
        'source': source, 'status': 'waiting',
        'limit_type': 'project_parallel_slots',
        'understanding': understanding or {},
    }
    with WAIT.open('a', encoding='utf-8') as f:
        f.write(json.dumps(row, ensure_ascii=False) + '\n')
    _append_ledger('wait_enqueue', {'id': wid, 'project_id': project_id})
    return {'ok': True, 'wait_id': wid, 'entry': row}


def list_wait_queue(limit: int = 30) -> dict:
    items = []
    if WAIT.is_file():
        for line in WAIT.read_text(encoding='utf-8').splitlines():
            if not line.strip():
                continue
            try:
                items.append(json.loads(line))
            except Exception:
                continue
    waiting = [x for x in items if x.get('status') == 'waiting']
    return {'ok': True, 'waiting': waiting[-limit:], 'n': len(waiting)}


def resume_wait_queue(*, max_n: int = 3) -> dict:
    """席位恢复后尝试继续等待任务（防重复：标记 started）。"""
    import aos_projects
    import resources
    gate = resources.gate()
    recon = reconcile_stale_slots()
    items = list_wait_queue(limit=100).get('waiting') or []
    started = []
    skipped = []
    lines = WAIT.read_text(encoding='utf-8').splitlines() if WAIT.is_file() else []
    updated = []
    changed = False
    for line in lines:
        if not line.strip():
            continue
        try:
            row = json.loads(line)
        except Exception:
            updated.append(line)
            continue
        if row.get('status') != 'waiting' or len(started) >= max_n:
            updated.append(json.dumps(row, ensure_ascii=False))
            continue
        pid = row.get('project_id') or 'veltrix'
        slot = aos_projects.can_accept_goal(pid, gate)
        if not slot.get('ok'):
            skipped.append(row.get('id'))
            updated.append(json.dumps(row, ensure_ascii=False))
            continue
        try:
            from aos_goal import submit
            r = submit(row.get('objective') or '', enqueue=True, auto_run=True, project_id=pid)
            if r.get('ok'):
                row['status'] = 'started'
                row['started_at'] = now()
                row['goal_result_id'] = (r.get('goal') or {}).get('id') or r.get('goal_id')
                started.append(row.get('id'))
                changed = True
            else:
                row['last_error'] = r.get('error')
                skipped.append(row.get('id'))
        except Exception as e:
            row['last_error'] = str(e)[:160]
            skipped.append(row.get('id'))
        updated.append(json.dumps(row, ensure_ascii=False))
    if changed or skipped:
        WAIT.write_text('\n'.join(updated) + ('\n' if updated else ''), encoding='utf-8')
    return {'ok': True, 'reconcile': recon, 'started': started, 'skipped': skipped, 'at': now()}


def explain_zh(snap: dict | None = None, *, project_id: str | None = None) -> str:
    snap = snap or snapshot()
    lines = ['【预算与限制（分类说明）】', '']
    pps = snap.get('project_parallel_slots') or {}
    lines.append(f"内部并发席位总量（分配后）：{pps.get('total_allocated')}（单位：并行 Goal 席位）")
    lines.append(f"来源：resources.gate.parallelism={pps.get('gate_parallelism')} × 权重分配")
    lines.append('注意：这不是 ChatGPT/API 真钱额度，也不是 Token 包月。')
    lines.append('')
    for p in pps.get('projects') or []:
        if project_id and p['id'] != project_id:
            continue
        lines.append(
            f"· {p['name']}（{p['id']}）：席位 {p['allocated_slots']} · "
            f"占用 {p['active_running']} · 剩余 {p['remaining_slots']} · "
            f"{'可受理' if p['can_accept'] else '席位已满'}"
        )
        for g in (p.get('running') or [])[:2]:
            lines.append(f"    占用中：{(g.get('objective') or '')[:40]}")
    hw = snap.get('task_concurrency') or {}
    lines.append('')
    lines.append(f"硬件/门禁：allow_new_tasks={hw.get('gate_allow_new_tasks')} parallelism={hw.get('parallelism')}")
    wq = snap.get('wait_queue') or {}
    lines.append(f"等待队列：{wq.get('n') or 0} 项")
    recon = snap.get('reconcile') or {}
    if recon.get('released_n'):
        lines.append(f"本次自动释放僵尸席位：{recon.get('released_n')}")
    return '\n'.join(lines)


def user_block_message(*, project_id: str, slot: dict, objective: str = '') -> dict:
    """席位满时的用户可见说明 + 是否已入队。"""
    cls = classify_block('parallel_slots_full', slot=slot)
    snap = snapshot()
    # 入队
    w = enqueue_wait(objective=objective, project_id=project_id, source='goal_gate')
    lines = [
        f"暂时无法立刻执行新的工程目标。",
        f"限制类型：{cls['zh_name']}（不是 AI 服务商额度，也不是真钱花光）。",
        f"项目：{project_id}",
        f"席位：可用 {slot.get('slots')} · 已占用 {slot.get('active')} · 剩余 {max(0, int(slot.get('slots') or 0) - int(slot.get('active') or 0))}",
        f"任务已进入等待队列：{w.get('wait_id')}",
        '席位因目标完成/失败释放，或系统自动清理僵尸占用后，会重新检查权限并继续。',
        '现在仍可：查进度、查预算、审批、暂停/取消、看系统状态。',
        '',
        explain_zh(snap, project_id=project_id),
    ]
    markup = {
        'inline_keyboard': [
            [
                {'text': '查看预算', 'callback_data': 'budget:view'},
                {'text': '查看阻塞原因', 'callback_data': 'budget:why'},
            ],
            [
                {'text': '查看等待队列', 'callback_data': 'budget:queue'},
                {'text': '释放僵尸席位', 'callback_data': 'budget:reconcile'},
            ],
            [
                {'text': '取消等待任务', 'callback_data': f"budget:cancel:{w.get('wait_id')}"},
            ],
        ]
    }
    return {
        'ok': False,
        'error': 'parallel_slots_full',
        'error_code': 'parallel_slots_full',
        'legacy_error': 'project_budget_exhausted',
        'limit_type': cls['limit_type'],
        'project_id': project_id,
        'slot': slot,
        'wait_id': w.get('wait_id'),
        'queued': True,
        'reply': '\n'.join(lines),
        'markup': markup,
        'snapshot': snap,
    }


def raise_internal_caps() -> dict:
    """在授权范围内提高偏保守的内部并发席位（不碰真钱/服务商）。"""
    import aos_projects
    doc = aos_projects.load_registry()
    bumps = {
        'veltrix': {'max_parallel_goals': 5, 'max_ai_per_cycle': 4},
        'medcore': {'max_parallel_goals': 3, 'max_ai_per_cycle': 3},
        'software': {'max_parallel_goals': 3, 'max_ai_per_cycle': 2},
        'webops': {'max_parallel_goals': 2, 'max_ai_per_cycle': 2},
        'assets': {'max_parallel_goals': 2, 'max_ai_per_cycle': 2},
        'knowledge': {'max_parallel_goals': 2, 'max_ai_per_cycle': 1},
        'brand': {'max_parallel_goals': 2, 'max_ai_per_cycle': 1},
    }
    changed = []
    for pid, b in bumps.items():
        proj = doc['projects'].get(pid)
        if not proj:
            continue
        budget = dict(proj.get('budget') or {})
        before = dict(budget)
        budget.update(b)
        proj['budget'] = budget
        # sync SEED aliases for omniverse-related work onto veltrix
        changed.append({'id': pid, 'before': before, 'after': budget})
    # ensure veltrix aliases cover aos modules
    v = doc['projects'].get('veltrix') or {}
    aliases = list(v.get('aliases') or [])
    for a in ('omniverse', 'omnivers', 'liberty', 'vitalis', 'paradox', 'matrix', 'veltrix-aos', 'aos'):
        if a not in aliases:
            aliases.append(a)
    v['aliases'] = aliases
    doc['projects']['veltrix'] = v
    aos_projects.save_registry(doc)
    # also bump in-memory SEED for fresh installs
    for pid, b in bumps.items():
        if pid in aos_projects.SEED:
            aos_projects.SEED[pid].setdefault('budget', {}).update(b)
    _append_ledger('raise_caps', {'changed': changed})
    RECEIPT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = RECEIPT / f"CAPS-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    _write(path, {'at': now(), 'changed': changed})
    return {'ok': True, 'changed': changed, 'receipt': str(path)}


def handle_nl(text: str) -> dict | None:
    """预算可视化自然语言；匹配则返回，否则 None。"""
    t = (text or '').strip()
    if not t:
        return None
    import re
    if re.search(r'(还有多少预算|查看预算|预算.*(多少|情况|用完)|哪个.*额度|为什么不执行|阻塞原因|等待队列|被阻塞的任务)', t):
        snap = snapshot()
        if re.search(r'为什么不执行|阻塞', t):
            reply = '【为什么可能不执行】\n' + explain_zh(snap)
            reply += '\n\n若你的指令是查进度/连设备/续 OMNIVERSE，不应走工程席位；请直接再说一次。'
        elif re.search(r'等待|阻塞的任务|队列', t):
            w = snap.get('wait_queue') or {}
            lines = [f"等待队列 {w.get('n') or 0} 项："]
            for e in (w.get('waiting') or [])[-8:]:
                lines.append(f"· {e.get('id')} [{e.get('project_id')}] {(e.get('objective') or '')[:50]}")
            if (w.get('n') or 0) == 0:
                lines.append('（当前为空）')
            reply = '\n'.join(lines)
        else:
            reply = explain_zh(snap)
        return {
            'ok': True, 'intent': 'budget', 'reply': reply, 'snapshot': snap,
            'markup': {
                'inline_keyboard': [[
                    {'text': '查看预算', 'callback_data': 'budget:view'},
                    {'text': '释放僵尸席位', 'callback_data': 'budget:reconcile'},
                    {'text': '重试等待队列', 'callback_data': 'budget:resume'},
                ]]
            },
        }
    if re.search(r'(暂停其他任务|优先执行我的|提高.*优先级)', t):
        # 用户直接任务优先：释放僵尸 + 尝试 resume
        recon = reconcile_stale_slots(max_age_hours=1.0)
        resumed = resume_wait_queue(max_n=2)
        return {
            'ok': True, 'intent': 'budget_priority',
            'reply': (
                f'已优先保障你的直接指令：释放僵尸席位 {recon.get("released_n")}；'
                f'尝试启动等待任务 {len(resumed.get("started") or [])}。\n'
                + explain_zh()
            ),
            'result': {'reconcile': recon, 'resume': resumed},
        }
    return None
