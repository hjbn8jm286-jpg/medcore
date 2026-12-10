#!/usr/bin/env python3
"""VELTRIX Ops —— 主动监测 → 维护计划 → 低风险执行 → 持续验证记录。

  ops.py plan            # 依据真实监测生成维护任务（不执行）
  ops.py run [--apply]   # 执行低风险任务（默认 dry-run）
  ops.py history         # 维护历史（触发原因/AI/节点/时间/操作/结果/证据）
"""
import argparse
import json
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import fsearch
import nodes
import phoenix

STORE = Path.home() / 'Veltrix-Workspace' / 'ops'
DECISIONS = Path.home() / 'Veltrix-Workspace' / 'logs' / 'resources-decisions.jsonl'
NODES = ('mac', 'windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch')
VM_NODES = ('macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch')
# 夜行 E0：探测超时缩短，避免 debian/间歇 No route 拖死 diagnose
PROBE_TIMEOUT = 5


def now():
    return datetime.now(timezone.utc).isoformat()


def _offline_nodes():
    offline = []
    for node in NODES:
        try:
            result = nodes.exec_command(node, 'echo OPS_OK', timeout=PROBE_TIMEOUT)
        except Exception as exc:  # noqa: BLE001 — 单节点失败不挡整表
            offline.append(node)
            continue
        if not (result.get('status') == 'completed' and 'OPS_OK' in (result.get('output') or '')):
            offline.append(node)
    return offline


def log_decision(state):
    """记录资源调度决策（仅在 level/并发变化时写一行）。"""
    DECISIONS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    inner = state.get('state') or state
    row = {'at': now(), 'level': inner.get('level'), 'parallelism': inner.get('parallelism'),
           'reason': inner.get('reason'), 'allow_new_tasks': state.get('allow_new_tasks')}
    previous = None
    if DECISIONS.is_file():
        try:
            lines = DECISIONS.read_text(encoding='utf-8').strip().splitlines()
            if lines:
                previous = json.loads(lines[-1])
        except (OSError, ValueError):
            previous = None
    if previous and previous.get('level') == row['level'] and \
            previous.get('parallelism') == row['parallelism']:
        return {'logged': False, 'note': '无变化'}
    with DECISIONS.open('a', encoding='utf-8') as handle:
        handle.write(json.dumps(row, ensure_ascii=False) + '\n')
    return {'logged': True, 'row': row}


def plan(simulate=None):
    """只读监测，产出维护任务清单；每项标注风险等级。"""
    tasks = []
    try:
        health = phoenix.monitor()
        res = health.get('resources') or {}
        if res:
            log_decision(res)
    except (OSError, ValueError) as exc:
        health = {'error': str(exc)[:120]}
    offline = _offline_nodes()
    for node in offline:
        tasks.append({'kind': 'reconnect', 'node': node, 'risk': 'low',
                      'reason': '节点不可达', 'action': '有限重试（最多 3 次）'})
        # VM 关机（而非网络抖动）时，重连没意义，需要上电
        if node in VM_NODES:
            tasks.append({'kind': 'power_on', 'node': node, 'risk': 'medium',
                          'reason': '虚拟机可能已关机（重连无效）',
                          'action': 'pool.start 上电（需确认，可能影响内存）'})
    try:
        verify = phoenix.verify('daily')
        if not verify.get('ok'):
            tasks.append({'kind': 'backup_reverify', 'risk': 'low',
                          'reason': '备份校验失败：' + str(verify.get('corrupt') or verify.get('missing')),
                          'action': '重新备份并校验'})
    except (OSError, ValueError):
        pass
    try:
        stats = fsearch.stats()
        if not stats.get('indexed'):
            tasks.append({'kind': 'index_refresh', 'risk': 'low',
                          'reason': '搜索索引为空', 'action': '重建索引'})
    except (OSError, ValueError):
        pass
    if simulate:
        tasks.append({'kind': 'reconnect', 'node': simulate, 'risk': 'low',
                      'reason': '【模拟】注入不可达节点用于测试（非真实故障）',
                      'action': '有限重试（最多 3 次）'})
    res = health.get('resources') or {}
    if res.get('level') == 'critical':
        tasks.append({'kind': 'resource_pause', 'risk': 'low',
                      'reason': '内存压力 critical', 'action': '暂停新任务'})
    return {'sampled_at': now(), 'health': health, 'offline': offline, 'tasks': tasks}


ALLOWED_KINDS = ('reconnect', 'backup_reverify', 'index_refresh', 'test_rerun', 'cache_cleanup')


def ai_plan(ai='claude', timeout=120):
    """AI 参与规划：把真实监测快照交给 AI，让其提出维护建议；规则引擎只接受白名单动作。"""
    import ai_hub
    import re as _re
    snapshot = plan()
    prompt = ('你是运维规划器。下面是七系统真实监测快照。请只输出 JSON 对象：'
              '{"tasks":[{"kind":"reconnect|backup_reverify|index_refresh|test_rerun|cache_cleanup",'
              '"node":"节点名或 null","reason":"依据"}]}。'
              '只能选择 above 白名单动作；不要建议系统升级/删除数据/改网络。\n'
              + json.dumps({'offline': snapshot['offline'],
                            'health': snapshot.get('health'),
                            'rule_tasks': snapshot['tasks']}, ensure_ascii=False, default=str)[:4000])
    task = ai_hub.new_adapter_task(ai, prompt, [], mode='read-only', timeout=timeout)
    result = ai_hub.run_adapter_task(task)
    accepted, rejected = [], []
    try:
        match = _re.search(r'\{.*\}', result.get('output') or '', _re.S)
        payload = json.loads(match.group(0)) if match else {}
        for item in payload.get('tasks', [])[:10]:
            kind = str(item.get('kind', ''))
            if kind in ALLOWED_KINDS:
                accepted.append({'kind': kind, 'node': item.get('node'),
                                 'risk': 'low', 'reason': '[AI] ' + str(item.get('reason', ''))[:160],
                                 'action': '规则引擎执行'})
            else:
                rejected.append(kind or 'unknown')
    except (ValueError, TypeError):
        pass
    return {'provider': result.get('provider'), 'status': result.get('status'),
            'accepted': accepted, 'rejected': rejected,
            'rule_tasks': snapshot['tasks'], 'offline': snapshot['offline']}


def watch(interval=20, duration=180):
    """事件驱动：按间隔检测状态变化，只在变化时记录（不做高频全量轮询）。"""
    import time as _t
    events = []
    previous = None
    deadline = _t.time() + duration
    while _t.time() < deadline:
        try:
            state = phoenix.monitor()
            current = tuple(sorted(n['node'] for n in state.get('nodes', {}).get('nodes', [])
                                   if not n.get('online', True))) if isinstance(
                state.get('nodes'), dict) else None
            if current is None:
                current = tuple(phoenix.monitor().get('offline', []))
        except (OSError, ValueError):
            current = ('error',)
        if previous is not None and current != previous:
            event = {'at': now(), 'kind': 'state_change', 'from': list(previous), 'to': list(current)}
            events.append(event)
            _record({**event, 'ok': True, 'evidence': 'watch'})
        previous = current
        _t.sleep(interval)
    return {'duration': duration, 'interval': interval, 'events': events,
            'note': '只在状态变化时记录，未变化不写日志'}


def _record(entry):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    path = STORE / 'history.json'
    if path.is_file():
        try:
            rows = json.loads(path.read_text(encoding='utf-8')).get('history', [])
        except (OSError, ValueError):
            rows = []
    rows.append(entry)
    path.write_text(json.dumps({'history': rows[-500:]}, ensure_ascii=False, indent=2),
                    encoding='utf-8')


def run(apply=False, simulate=None, use_ai=False):
    planned = plan(simulate)
    if use_ai:
        ai = ai_plan()
        planned['tasks'] = planned['tasks'] + ai['accepted']
    executed = []
    for task in planned['tasks']:
        if task['risk'] != 'low':
            executed.append({**task, 'executed': False, 'note': '高风险，等待确认'})
            continue
        if not apply:
            executed.append({**task, 'executed': False, 'note': 'dry-run'})
            continue
        entry = {'id': uuid.uuid4().hex[:8], 'kind': task['kind'], 'node': task.get('node'),
                 'at': now(), 'reason': task['reason'], 'action': task['action'], 'ai': 'none'}
        if task['kind'] == 'reconnect':
            result = phoenix.ping(task['node'], 3)
            entry.update({'ok': result.get('ok'), 'evidence': result.get('attempts')})
        elif task['kind'] == 'backup_reverify':
            result = phoenix.backup('daily')
            entry.update({'ok': result.get('verify', {}).get('ok'), 'evidence': result.get('verify')})
        elif task['kind'] == 'index_refresh':
            result = fsearch.index()
            entry.update({'ok': bool(result.get('count')), 'evidence': {'count': result.get('count')}})
        elif task['kind'] == 'cache_cleanup':
            import shutil
            removed = 0
            for cache in (Path.home() / 'Veltrix-Workspace').rglob('__pycache__'):
                shutil.rmtree(cache, ignore_errors=True)
                removed += 1
            entry.update({'ok': True, 'evidence': {'caches_removed': removed}})
        else:
            entry.update({'ok': True, 'evidence': 'no-op'})
        _record(entry)
        executed.append({**task, 'executed': True, 'ok': entry.get('ok'), 'evidence': entry.get('evidence')})
    return {'apply': apply, 'planned': len(planned['tasks']), 'results': executed,
            'note': '只执行 low 风险；dry-run 不落任何变更'}


def history(limit=20):
    path = STORE / 'history.json'
    if not path.is_file():
        return {'count': 0, 'rows': []}
    rows = json.loads(path.read_text(encoding='utf-8')).get('history', [])
    return {'count': len(rows), 'rows': rows[-limit:]}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('plan')
    ru = sub.add_parser('run')
    ru.add_argument('--apply', action='store_true')
    ru.add_argument('--simulate')
    ru.add_argument('--ai', action='store_true')
    w = sub.add_parser('watch')
    w.add_argument('--interval', type=int, default=20)
    w.add_argument('--duration', type=int, default=180)
    pl = sub.add_parser('ai-plan')
    pl.add_argument('--ai', default='claude')
    pl = sub.add_parser('plan2')
    his = sub.add_parser('history')
    his.add_argument('--limit', type=int, default=20)
    a = parser.parse_args(argv)
    if a.action == 'plan':
        print(json.dumps(plan(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'watch':
        print(json.dumps(watch(a.interval, a.duration), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'ai-plan':
        print(json.dumps(ai_plan(a.ai), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'run':
        print(json.dumps(run(a.apply, getattr(a, 'simulate', None), getattr(a, 'ai', False)), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'history':
        print(json.dumps(history(a.limit), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
