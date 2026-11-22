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
NODES = ('mac', 'windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch')


def now():
    return datetime.now(timezone.utc).isoformat()


def _offline_nodes():
    offline = []
    for node in NODES:
        result = nodes.exec_command(node, 'echo OPS_OK', timeout=12)
        if not (result.get('status') == 'completed' and 'OPS_OK' in (result.get('output') or '')):
            offline.append(node)
    return offline


def plan(simulate=None):
    """只读监测，产出维护任务清单；每项标注风险等级。"""
    tasks = []
    try:
        health = phoenix.monitor()
    except (OSError, ValueError) as exc:
        health = {'error': str(exc)[:120]}
    offline = _offline_nodes()
    for node in offline:
        tasks.append({'kind': 'reconnect', 'node': node, 'risk': 'low',
                      'reason': '节点不可达', 'action': '有限重试（最多 3 次）'})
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


def run(apply=False, simulate=None):
    planned = plan(simulate)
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
    pl = sub.add_parser('plan2')
    his = sub.add_parser('history')
    his.add_argument('--limit', type=int, default=20)
    a = parser.parse_args(argv)
    if a.action == 'plan':
        print(json.dumps(plan(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'run':
        print(json.dumps(run(a.apply, getattr(a, 'simulate', None)), ensure_ascii=False, indent=2))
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
