#!/usr/bin/env python3
"""VELTRIX Autonomy —— 自主决策闭环（一次 cycle 走完 7 步）。

  autonomy.py cycle [--simulate ghost] [--ai cursor] [--reviewer claude]
  autonomy.py status

闭环：Monitor → Diagnose → Plan → Policy → Execute → Verify → Learn
安全：AI 只能从白名单选动作；高风险只报告不执行；AI 不能改策略。
"""
import argparse
import json
import sys
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import knowledge
import ops
import phoenix

STORE = Path.home() / 'Veltrix-Workspace' / 'autonomy'
LOW_RISK = {'reconnect', 'backup_reverify', 'index_refresh', 'test_rerun', 'cache_cleanup'}
BUDGET = {'max_tasks': 3, 'max_seconds': 240, 'max_retries': 2}
# auto 模式下探测可能被 debian No-route 拖死；限时兜底，保证 Goal Engine 仍能跑完
MONITOR_TIMEOUT = 25
PLAN_TIMEOUT = 30
GOAL_TIMEOUT = 90


def now():
    return datetime.now(timezone.utc).isoformat()


def _call_timeout(fn, timeout, default):
    """Daemon-thread 超时：阻塞 I/O 无法打断时仍返回默认值，且不拖死进程退出。"""
    import threading
    box = {}

    def runner():
        try:
            box['value'] = fn()
        except Exception as exc:  # noqa: BLE001
            box['error'] = exc

    thread = threading.Thread(target=runner, daemon=True)
    thread.start()
    thread.join(timeout)
    if thread.is_alive():
        return default
    if 'error' in box:
        return default
    return box.get('value', default)


def _audit(cycle):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = STORE / 'cycles.json'
    rows = []
    if path.is_file():
        try:
            rows = json.loads(path.read_text(encoding='utf-8')).get('cycles', [])
        except (OSError, ValueError):
            rows = []
    rows.append(cycle)
    path.write_text(json.dumps({'cycles': rows[-200:]}, ensure_ascii=False, indent=2),
                    encoding='utf-8')


def cycle(simulate=None, ai='cursor', reviewer='claude', apply=True, auto=False):
    """auto=True：无真实异常时只记录监测，不调用 AI（省额度）。"""
    started = time.time()
    run_id = uuid.uuid4().hex[:8]
    trace = {'id': run_id, 'started_at': now(), 'steps': []}

    # 0) Goal Engine 先跑（auto）：避免 monitor/plan 卡死时永远到不了目标引擎
    if auto:
        try:
            import aos_goal
            goal = _call_timeout(
                lambda: aos_goal.submit(
                    '只读巡检节点资源池与 Debian 可达性（含 Windows L2 降级）',
                    enqueue=False,
                    auto_run=True,
                ),
                GOAL_TIMEOUT,
                {'ok': False, 'status': 'timeout', 'error': 'goal_engine_timeout_%ss' % GOAL_TIMEOUT},
            )
            trace['steps'].append({
                'step': 'goal_engine',
                'ok': bool(goal.get('ok')),
                'goal_id': goal.get('goal_id'),
                'status': goal.get('status'),
                'error': goal.get('error'),
            })
        except Exception as exc:  # noqa: BLE001 — 障碍不挡后续 cycle
            trace['steps'].append({'step': 'goal_engine', 'ok': False, 'error': str(exc)[:160]})

    # 1) Monitor（auto 限时；超时用空快照继续）
    if auto:
        health = _call_timeout(
            phoenix.monitor,
            MONITOR_TIMEOUT,
            {'nodes': {'online': [], 'note': 'monitor_timeout'}, 'flow': {'total': 0},
             'sampled_at': now(), 'timeout': True},
        )
    else:
        health = phoenix.monitor()
    trace['steps'].append({
        'step': 'monitor',
        'nodes_online': (health.get('nodes') or {}).get('online'),
        'flow_total': (health.get('flow') or {}).get('total'),
        'timeout': bool(health.get('timeout')),
    })

    # 2) Diagnose（真实异常 + 可选模拟；auto 限时）
    if auto:
        planned = _call_timeout(
            lambda: ops.plan(simulate),
            PLAN_TIMEOUT,
            {'offline': [], 'tasks': [], 'timeout': True, 'sampled_at': now()},
        )
    else:
        planned = ops.plan(simulate)
    offline = planned.get('offline') or []
    if auto and (planned.get('timeout') or (not offline and not planned.get('tasks'))):
        note = 'diagnose_timeout' if planned.get('timeout') else '无真实异常，auto 模式跳过 AI'
        trace['steps'].append({'step': 'diagnose', 'offline': offline, 'rule_tasks': len(planned.get('tasks') or []),
                               'skipped': note, 'timeout': bool(planned.get('timeout'))})
        trace['elapsed_seconds'] = round(time.time() - started, 1)
        trace['finished_at'] = now()
        # goal_engine 已跑则以其为准计入 ok
        ge = next((s for s in trace['steps'] if s.get('step') == 'goal_engine'), None)
        trace['ok'] = True if ge is None else bool(ge.get('ok'))
        _audit(trace)
        return trace
    trace['steps'].append({'step': 'diagnose', 'offline': offline,
                           'rule_tasks': len(planned.get('tasks', []))})

    # 3) Plan（AI 参与，仅白名单）
    ai_result = None
    try:
        ai_result = ops.ai_plan(ai)
        trace['steps'].append({'step': 'plan', 'provider': ai_result.get('provider'),
                               'accepted': len(ai_result.get('accepted', [])),
                               'rejected': ai_result.get('rejected')})
    except (OSError, ValueError) as exc:
        trace['steps'].append({'step': 'plan', 'error': str(exc)[:120]})

    candidates = list(planned.get('tasks', []))
    if ai_result:
        candidates += ai_result.get('accepted', [])

    # 4) Policy Check（风险 + 预算；AI 不可绕过）
    approved, blocked = [], []
    seen = set()
    for task in candidates:
        key = (task.get('kind'), task.get('node'))
        if key in seen:
            continue
        seen.add(key)
        if task.get('kind') not in LOW_RISK:
            blocked.append({**task, 'reason_block': '不在低风险白名单，需人工确认'})
        elif len(approved) >= BUDGET['max_tasks']:
            blocked.append({**task, 'reason_block': '超出单轮任务预算'})
        else:
            approved.append(task)
    trace['steps'].append({'step': 'policy', 'approved': len(approved), 'blocked': len(blocked),
                           'budget': BUDGET})

    # 5) Execute（仅低风险）
    executed = []
    if apply:
        for task in approved:
            entry = ops_run_one(task)
            executed.append(entry)
    trace['steps'].append({'step': 'execute', 'results': executed})

    # 6) Verify（逐项真实检查，不靠计数）
    checks = []
    # 按层级判定：常驻/保护层离线算失败；按需/冷备层离线属正常（可随时上电）
    try:
        import standby
        profile = standby.load_profile()
        strict = set(profile.get('always', [])) | set(profile.get('protected', []))
    except (ImportError, OSError, ValueError):
        strict = set()
    for node in (planned.get('offline') or []):
        probe = phoenix.ping(node, 1, 0.2)
        required = (node in strict) or (not strict)   # 无配置时退回「全部必需」
        checks.append({'check': 'node_reachable', 'node': node,
                       'required': required,
                       'ok': bool(probe.get('ok')),
                       'evidence': (probe.get('attempts') or [{}])[0].get('detail', '')[:80]})
    for entry in executed:
        checks.append({'check': 'action_result', 'kind': entry.get('kind'),
                       'node': entry.get('node'), 'ok': bool(entry.get('ok'))})
    try:
        backup = phoenix.verify('daily')
        checks.append({'check': 'backup_integrity', 'ok': bool(backup.get('ok')),
                       'evidence': {'files': backup.get('files'),
                                    'corrupt': backup.get('corrupt')[:3]}})
    except (OSError, ValueError) as exc:
        checks.append({'check': 'backup_integrity', 'ok': False, 'evidence': str(exc)[:80]})
    # 有 "node_reachable" 的就以它为准；否则看 backup
    reachable_checks = [c for c in checks if c['check'] == 'node_reachable']
    required_checks = [c for c in reachable_checks if c.get('required')]
    if reachable_checks:
        # 只看「本应在线」的节点；按需层离线不判失败
        verified = all(c['ok'] for c in required_checks) if required_checks else True
    else:
        verified = all(c['ok'] for c in checks)
    required_pass = sum(1 for c in required_checks if c['ok'])
    total_pass = sum(1 for c in checks if c['ok'])
    detail = ('必需 %d/%d 通过（按需层离线不计）；合计 %d 项，%d 通过'
              % (required_pass, len(required_checks), len(checks), total_pass))
    trace['steps'].append({'step': 'verify', 'checks': checks, 'ok': verified,
                           'required_total': len(required_checks),
                           'required_pass': required_pass, 'detail': detail})
    still_offline = [c['node'] for c in reachable_checks if not c['ok']]

    # 7) Learn（写 Memory + 审计）
    summary = 'cycle %s：%d 个异常，批准 %d，执行 %d，剩余异常 %d' % (
        run_id, len(offline), len(approved), len(executed), len(still_offline))
    try:
        knowledge.record('veltrix/autonomy', 'recovery', summary,
                         {'cycle': run_id, 'offline': offline, 'executed': len(executed)})
    except (OSError, ValueError) as exc:
        summary += '（memory 写入失败：%s）' % str(exc)[:60]
    review = None
    if reviewer and executed:
        try:
            import ai_hub
            prompt = ('请独立审查本次自动维护：是否合理、有无遗漏或风险？输出 3 句以内中文结论。\\n'
                      + json.dumps({'offline': offline, 'executed': executed,
                                    'after': still_offline}, ensure_ascii=False, default=str)[:2500])
            task = ai_hub.new_adapter_task(reviewer, prompt, [], mode='read-only', timeout=120)
            result = ai_hub.run_adapter_task(task)
            review = {'provider': result.get('provider'), 'status': result.get('status'),
                      'text': (result.get('output') or '')[:600]}
        except (OSError, ValueError) as exc:
            review = {'error': str(exc)[:120]}
    # 同步到 Notion（尽力而为，失败不影响闭环结论）
    notion_state = None
    try:
        import notion
        notion_state = notion.push('veltrix/autonomy', limit=1)
    except (ImportError, OSError, ValueError) as exc:
        notion_state = {'error': str(exc)[:100]}
    trace['steps'].append({'step': 'learn', 'summary': summary, 'review': review,
                           'notion': notion_state})

    trace['elapsed_seconds'] = round(time.time() - started, 1)
    trace['finished_at'] = now()
    trace['ok'] = True
    _audit(trace)
    return trace


def ops_run_one(task):
    """执行单个低风险维护任务（复用 ops.run 的单任务逻辑）。"""
    import subprocess
    entry = {'kind': task.get('kind'), 'node': task.get('node'), 'at': now()}
    if task['kind'] == 'reconnect':
        result = phoenix.ping(task['node'], 3)
        entry.update({'ok': result.get('ok'), 'evidence': {'attempts': len(result.get('attempts', []))}})
    elif task['kind'] == 'backup_reverify':
        result = phoenix.backup('daily')
        entry.update({'ok': result.get('verify', {}).get('ok'), 'evidence': result.get('verify')})
    elif task['kind'] == 'index_refresh':
        import fsearch
        result = fsearch.index()
        entry.update({'ok': bool(result.get('count')), 'evidence': {'count': result.get('count')}})
    elif task['kind'] == 'cache_cleanup':
        removed = 0
        for cache in (Path.home() / 'Veltrix-Workspace').rglob('__pycache__'):
            import shutil
            shutil.rmtree(cache, ignore_errors=True)
            removed += 1
        entry.update({'ok': True, 'evidence': {'caches_removed': removed}})
    else:
        entry.update({'ok': False, 'evidence': '未实现的动作'})
    return entry


def status():
    path = STORE / 'cycles.json'
    if not path.is_file():
        return {'cycles': 0}
    rows = json.loads(path.read_text(encoding='utf-8')).get('cycles', [])
    return {'cycles': len(rows), 'last': rows[-1] if rows else None}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    cy = sub.add_parser('cycle')
    cy.add_argument('--simulate')
    cy.add_argument('--ai', default='cursor')
    cy.add_argument('--reviewer', default='claude')  # 候补审查者
    cy.add_argument('--dry-run', action='store_true')
    cy.add_argument('--auto', action='store_true')
    sub.add_parser('status')
    a = parser.parse_args(argv)
    if a.action == 'cycle':
        print(json.dumps(cycle(a.simulate, a.ai, a.reviewer, not a.dry_run, getattr(a, 'auto', False)),
                         ensure_ascii=False, indent=2))
        return 0
    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
