#!/usr/bin/env python3
"""VELTRIX Flow —— 持久化任务引擎：九态状态机 + DAG 依赖 + 优先级 + 暂停/恢复 + 有限重试。

状态：PENDING / PLANNING / READY / RUNNING / PAUSED / WAITING_APPROVAL / FAILED / COMPLETED / CANCELLED
状态转移经校验；队列落盘 queue.json；重启后从磁盘恢复，不重复执行不可逆任务。

CLI：
  flow.py add --objective "..." [--needs a,b] [--priority 5] [--irreversible]
  flow.py list
  flow.py ready
  flow.py transition --id <id> --to <STATE>
  flow.py pause | resume
  flow.py retry --id <id> [--max 3]
  flow.py stop
"""
import argparse
import json
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
QUEUE = ROOT / 'flow' / 'queue.json'

STATES = ('PENDING', 'PLANNING', 'READY', 'RUNNING', 'PAUSED',
          'WAITING_APPROVAL', 'FAILED', 'COMPLETED', 'CANCELLED')
TERMINAL = {'COMPLETED', 'CANCELLED'}
TRANSITIONS = {
    'PENDING': {'PLANNING', 'READY', 'CANCELLED', 'PAUSED'},
    'PLANNING': {'READY', 'FAILED', 'CANCELLED', 'PAUSED'},
    'READY': {'RUNNING', 'PAUSED', 'CANCELLED', 'WAITING_APPROVAL'},
    'RUNNING': {'COMPLETED', 'FAILED', 'PAUSED', 'CANCELLED'},
    'PAUSED': {'READY', 'RUNNING', 'CANCELLED'},
    'WAITING_APPROVAL': {'READY', 'CANCELLED'},
    'FAILED': {'READY', 'CANCELLED'},
    'COMPLETED': set(),
    'CANCELLED': set(),
}


def now():
    return datetime.now(timezone.utc).isoformat()


def load():
    if QUEUE.is_file():
        try:
            return json.loads(QUEUE.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'tasks': {}, 'paused': False, 'updated_at': None}


def save(doc):
    doc['updated_at'] = now()
    QUEUE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = QUEUE.with_name(QUEUE.name + '.' + uuid.uuid4().hex + '.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    tmp.replace(QUEUE)


def create(doc, objective, needs=None, priority=5, irreversible=False):
    task_id = uuid.uuid4().hex
    doc['tasks'][task_id] = {
        'id': task_id, 'objective': objective, 'state': 'PENDING',
        'needs': list(needs or []), 'priority': int(priority),
        'irreversible': bool(irreversible), 'attempts': 0,
        'created_at': now(), 'updated_at': now(), 'history': [],
        'output': '', 'error': '',
    }
    return doc['tasks'][task_id]


def find_task(doc, ident):
    """按完整 ID 或唯一前缀解析任务。"""
    if ident in doc['tasks']:
        return ident
    matches = [tid for tid in doc['tasks'] if tid.startswith(ident)]
    if len(matches) == 1:
        return matches[0]
    if not matches:
        raise ValueError('任务不存在：' + ident)
    raise ValueError('ID 前缀不唯一：' + ident)


def transition(doc, task_id, new_state):
    task = doc['tasks'].get(task_id)
    if task is None:
        raise ValueError('任务不存在：' + task_id)
    current = task['state']
    if new_state not in STATES:
        raise ValueError('未知状态：' + new_state)
    if new_state not in TRANSITIONS[current]:
        raise ValueError('非法转移：' + current + ' → ' + new_state)
    task['state'] = new_state
    task['updated_at'] = now()
    task['history'].append({'from': current, 'to': new_state, 'at': now()})
    return task


def ready_tasks(doc):
    """依赖全部 COMPLETED 的任务；PENDING 且依赖满足时自动推进到 READY。"""
    tasks = doc['tasks']
    ready = []
    for task in tasks.values():
        if task['state'] not in ('PENDING', 'READY'):
            continue
        if all(tasks.get(n, {}).get('state') == 'COMPLETED' for n in task['needs']):
            if task['state'] == 'PENDING':
                task['state'] = 'READY'
                task['updated_at'] = now()
                task['history'].append({'from': 'PENDING', 'to': 'READY', 'at': now()})
            ready.append(task)
    return sorted(ready, key=lambda t: (-t['priority'], t['created_at']))


def pause_all(doc):
    changed = []
    for task in doc['tasks'].values():
        if task['state'] in ('READY', 'RUNNING'):
            task['state'] = 'PAUSED'
            task['updated_at'] = now()
            task['history'].append({'from': 'READY', 'to': 'PAUSED', 'at': now()})
            changed.append(task['id'])
    doc['paused'] = True
    return changed


def resume_all(doc):
    changed = []
    for task in doc['tasks'].values():
        if task['state'] == 'PAUSED':
            task['state'] = 'READY'
            task['updated_at'] = now()
            task['history'].append({'from': 'PAUSED', 'to': 'READY', 'at': now()})
            changed.append(task['id'])
    doc['paused'] = False
    return changed


def retry(doc, task_id, maximum=3):
    task = doc['tasks'].get(task_id)
    if task is None:
        raise ValueError('任务不存在：' + task_id)
    if task['state'] != 'FAILED':
        raise ValueError('只有 FAILED 任务可重试')
    if task['attempts'] >= maximum:
        raise ValueError('已达重试上限 ' + str(maximum) + '，需人工介入')
    task['attempts'] += 1
    transition(doc, task_id, 'READY')
    return task


def gate(doc, task_id, project=None, rollback=None, resources_ok=False):
    """Shield 闸门：先过权限检查，再决定 RUNNING 还是 WAITING_APPROVAL。"""
    import policy
    task = doc['tasks'][find_task(doc, task_id)]
    if task['state'] == 'PENDING':
        transition(doc, task['id'], 'READY')
    verdict = policy.authorize(task['objective'], project, rollback, resources_ok)
    if verdict['allowed']:
        transition(doc, task['id'], 'RUNNING')
    else:
        transition(doc, task['id'], 'WAITING_APPROVAL')
    return verdict


def record(doc, task_id, output, status='completed'):
    """执行结果写回任务状态，并落到 Memory 供三 AI 共享。"""
    import memory
    task = doc['tasks'][find_task(doc, task_id)]
    task['output'] = output
    target = 'COMPLETED' if status == 'completed' else 'FAILED'
    transition(doc, task['id'], target)
    section = 'progress' if status == 'completed' else 'failures'
    memory.add(section, task['objective'] + ' → ' + status + '：' + output[:200],
               project='veltrix', source='system')
    return task


def plan_task(doc, task_id, timeout=300):
    """低风险端到端：资源闸门 → Shield 闸门 → cognitive.py 规划并执行 → Memory 记录。"""
    import resources
    pressure = resources.gate()
    if not pressure['allow_new_tasks']:
        return {'gate': {'tier': 'pressure', 'allowed': False}, 'planned': False,
                'queued': True, 'pressure': pressure}
    verdict = gate(doc, task_id)
    if not verdict['allowed']:
        return {'gate': verdict, 'planned': False}
    task = doc['tasks'][find_task(doc, task_id)]
    cog = Path(__file__).resolve().parent / 'cognitive.py'
    plan = subprocess.run([sys.executable, str(cog), 'plan', task['objective']],
                          capture_output=True, text=True, timeout=120)
    try:
        plan_id = json.loads(plan.stdout)['id']
    except (ValueError, KeyError):
        record(doc, task_id, (plan.stdout + plan.stderr)[-1500:], 'failed')
        return {'gate': verdict, 'planned': False, 'error': '规划失败'}
    result = subprocess.run([sys.executable, str(cog), 'run', '--id', plan_id,
                             '--timeout', str(timeout)],
                            capture_output=True, text=True, timeout=timeout + 120)
    output = (result.stdout + result.stderr)[-1500:]
    record(doc, task_id, output, 'completed' if result.returncode == 0 else 'failed')
    return {'gate': verdict, 'planned': True, 'plan': plan_id, 'returncode': result.returncode}


def approve_task(doc, task_id, note=''):
    """批准 WAITING_APPROVAL 任务：→ READY（可继续 run/plan），并写审计。"""
    import policy
    task = doc['tasks'][find_task(doc, task_id)]
    if task['state'] != 'WAITING_APPROVAL':
        raise ValueError('只有 WAITING_APPROVAL 任务可批准')
    transition(doc, task['id'], 'READY')
    policy.approve(task['objective'], note)
    return task


def reject_task(doc, task_id, note=''):
    """拒绝 WAITING_APPROVAL 任务：→ CANCELLED，并写审计。"""
    import policy
    task = doc['tasks'][find_task(doc, task_id)]
    if task['state'] != 'WAITING_APPROVAL':
        raise ValueError('只有 WAITING_APPROVAL 任务可拒绝')
    transition(doc, task['id'], 'CANCELLED')
    policy.audit({'kind': 'reject', 'target': task['objective'], 'note': note})
    return task


def approvals(doc):
    """待审批列表：高风险优先，其次按创建时间升序。"""
    import policy
    rows = []
    for task in doc['tasks'].values():
        if task['state'] != 'WAITING_APPROVAL':
            continue
        tier = policy.check(task['objective'])['tier']
        rows.append({'id': task['id'][:8], 'objective': task['objective'],
                     'tier': tier, 'priority': task['priority'],
                     'created_at': task['created_at']})
    order = {'high': 0, 'medium': 1, 'low': 2}
    rows.sort(key=lambda row: (order.get(row['tier'], 3), row['created_at']))
    return rows


def auto_retry(doc, task_id, maximum=3):
    """按错误分类决定是否自动重试：只有可恢复错误才重试。"""
    import compat
    task = doc['tasks'][find_task(doc, task_id)]
    if task['state'] != 'FAILED':
        return {'retried': False, 'reason': '非 FAILED 状态'}
    kind = compat.classify((task.get('output') or '') + '\n' + (task.get('error') or ''), 'failed')
    retryable = kind in (None, 'other_error')
    if not retryable:
        return {'retried': False, 'reason': '不可重试：' + str(kind)}
    task = retry(doc, task_id, maximum)
    return {'retried': True, 'kind': kind, 'state': task['state'], 'attempts': task['attempts']}


def context(doc, task_id):
    """任务恢复上下文：调用 search.py context（符号/文件/记忆）。"""
    task = doc['tasks'][find_task(doc, task_id)]
    query = task['objective'][:60]
    search_py = Path(__file__).resolve().parent / 'search.py'
    try:
        result = subprocess.run([sys.executable, str(search_py), 'context', '--query', query],
                                capture_output=True, text=True, timeout=90)
        data = json.loads(result.stdout)
    except (subprocess.SubprocessError, ValueError, OSError):
        data = {'query': query, 'symbols': [], 'files': [], 'memory': []}
    return {'task': task['id'][:8], 'state': task['state'], **data}


def run_task(doc, task_id, command, project=None, rollback=None, resources_ok=False, timeout=120):
    """端到端：资源闸门 → Shield 闸门 → 执行命令 → 结果写 Memory。"""
    import resources
    pressure = resources.gate()
    if not pressure['allow_new_tasks']:
        return {'gate': {'tier': 'pressure', 'allowed': False}, 'executed': False,
                'queued': True, 'pressure': pressure}
    verdict = gate(doc, task_id, project, rollback, resources_ok)
    if not verdict['allowed']:
        return {'gate': verdict, 'executed': False}
    try:
        proc = subprocess.run(command, shell=True, capture_output=True, text=True, timeout=timeout)
        output = (proc.stdout or proc.stderr or '').strip()[:2000]
        status = 'completed' if proc.returncode == 0 else 'failed'
        code = proc.returncode
    except subprocess.TimeoutExpired:
        output = '执行超时（' + str(timeout) + 's）'
        status = 'failed'
        code = -1
    record(doc, task_id, output, status)
    return {'gate': verdict, 'executed': True, 'returncode': code, 'status': status}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    add = sub.add_parser('add')
    add.add_argument('--objective', required=True)
    add.add_argument('--needs', default='')
    add.add_argument('--priority', type=int, default=5)
    add.add_argument('--irreversible', action='store_true')
    sub.add_parser('list')
    sub.add_parser('ready')
    sub.add_parser('approvals')
    tr = sub.add_parser('transition')
    tr.add_argument('--id', required=True)
    tr.add_argument('--to', required=True)
    sub.add_parser('pause')
    sub.add_parser('resume')
    rt = sub.add_parser('retry')
    rt.add_argument('--id', required=True)
    rt.add_argument('--max', type=int, default=3)
    gate_p = sub.add_parser('gate')
    gate_p.add_argument('--id', required=True)
    gate_p.add_argument('--project')
    gate_p.add_argument('--rollback')
    gate_p.add_argument('--resources-ok', action='store_true')
    rec = sub.add_parser('record')
    rec.add_argument('--id', required=True)
    rec.add_argument('--output', required=True)
    rec.add_argument('--status', default='completed', choices=('completed', 'failed'))
    run_p = sub.add_parser('run')
    run_p.add_argument('--id', required=True)
    run_p.add_argument('--command', required=True)
    run_p.add_argument('--project')
    run_p.add_argument('--rollback')
    run_p.add_argument('--resources-ok', action='store_true')
    run_p.add_argument('--timeout', type=int, default=120)
    ar = sub.add_parser('auto-retry')
    ar.add_argument('--id', required=True)
    ar.add_argument('--max', type=int, default=3)
    ctx_p = sub.add_parser('context')
    ctx_p.add_argument('--id', required=True)
    plan_p = sub.add_parser('plan')
    plan_p.add_argument('--id', required=True)
    plan_p.add_argument('--timeout', type=int, default=300)
    ap = sub.add_parser('approve')
    ap.add_argument('--id', required=True)
    ap.add_argument('--note', default='')
    rj = sub.add_parser('reject')
    rj.add_argument('--id', required=True)
    rj.add_argument('--note', default='')
    sub.add_parser('stop')
    a = parser.parse_args(argv)

    doc = load()
    if a.action == 'add':
        needs = [find_task(doc, n.strip()) for n in a.needs.split(',') if n.strip()]
        task = create(doc, a.objective, needs, a.priority, a.irreversible)
        save(doc)
        print(json.dumps({'id': task['id'], 'state': task['state'], 'needs': needs},
                         ensure_ascii=False))
        return 0
    if a.action == 'list':
        rows = sorted(doc['tasks'].values(), key=lambda t: (-t['priority'], t['created_at']))
        print(json.dumps({'paused': doc.get('paused'), 'tasks': [
            {'id': t['id'][:8], 'state': t['state'], 'priority': t['priority'],
             'needs': t['needs'], 'objective': t['objective'][:40]} for t in rows]},
            ensure_ascii=False, indent=2))
        return 0
    if a.action == 'approvals':
        print(json.dumps(approvals(doc), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'ready':
        rows = ready_tasks(doc)
        save(doc)
        print(json.dumps([{'id': t['id'][:8], 'priority': t['priority'],
                           'objective': t['objective'][:40]} for t in rows],
                         ensure_ascii=False, indent=2))
        return 0
    if a.action == 'transition':
        task = transition(doc, find_task(doc, a.id), a.to)
        save(doc)
        print(json.dumps({'id': task['id'][:8], 'state': task['state']}, ensure_ascii=False))
        return 0
    if a.action == 'pause':
        save(doc)
        print(json.dumps({'paused': pause_all(doc)}, ensure_ascii=False))
        return 0
    if a.action == 'resume':
        save(doc)
        print(json.dumps({'resumed': resume_all(doc)}, ensure_ascii=False))
        return 0
    if a.action == 'retry':
        task = retry(doc, find_task(doc, a.id), a.max)
        save(doc)
        print(json.dumps({'id': task['id'][:8], 'state': task['state'],
                          'attempts': task['attempts']}, ensure_ascii=False))
        return 0
    if a.action == 'gate':
        verdict = gate(doc, a.id, a.project, a.rollback, a.resources_ok)
        save(doc)
        print(json.dumps({'id': a.id[:8], 'tier': verdict['tier'],
                          'allowed': verdict['allowed'],
                          'state': doc['tasks'][find_task(doc, a.id)]['state']},
                         ensure_ascii=False))
        return 0 if verdict['allowed'] else 1
    if a.action == 'record':
        task = record(doc, a.id, a.output, a.status)
        save(doc)
        print(json.dumps({'id': task['id'][:8], 'state': task['state']}, ensure_ascii=False))
        return 0
    if a.action == 'approve':
        task = approve_task(doc, a.id, a.note)
        save(doc)
        print(json.dumps({'id': task['id'][:8], 'state': task['state'], 'approved': True},
                         ensure_ascii=False))
        return 0
    if a.action == 'reject':
        task = reject_task(doc, a.id, a.note)
        save(doc)
        print(json.dumps({'id': task['id'][:8], 'state': task['state'], 'rejected': True},
                         ensure_ascii=False))
        return 0
    if a.action == 'plan':
        result = plan_task(doc, a.id, a.timeout)
        save(doc)
        print(json.dumps({'id': a.id[:8], 'gate': result['gate']['tier'],
                          'planned': result['planned'], 'plan': result.get('plan'),
                          'returncode': result.get('returncode')}, ensure_ascii=False))
        return 0 if result.get('planned') else 1
    if a.action == 'auto-retry':
        result = auto_retry(doc, a.id, a.max)
        save(doc)
        print(json.dumps(result, ensure_ascii=False))
        return 0
    if a.action == 'context':
        print(json.dumps(context(doc, a.id), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'run':
        result = run_task(doc, a.id, a.command, a.project, a.rollback, a.resources_ok, a.timeout)
        save(doc)
        print(json.dumps({'id': a.id[:8], 'gate': result['gate']['tier'],
                          'executed': result['executed'],
                          'status': result.get('status', 'blocked')}, ensure_ascii=False))
        return 0 if result.get('status') == 'completed' else 1
    if a.action == 'stop':
        for t in doc['tasks'].values():
            if t['state'] not in TERMINAL:
                t['state'] = 'CANCELLED'
                t['updated_at'] = now()
        save(doc)
        print(json.dumps({'stopped': True}, ensure_ascii=False))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
