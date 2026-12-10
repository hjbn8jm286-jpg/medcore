#!/usr/bin/env python3
"""VELTRIX Orchestrator —— 统一任务视图 + 资源感知调度。

  orchestrator.py inventory     # 汇总所有来源的任务与系统状态
  orchestrator.py pick --kind build --family linux   # 资源感知选节点
  orchestrator.py queue         # 待执行/失败任务
"""
import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import flow
import lease
import standby

FAMILY = {'mac': 'darwin', 'macos-vm': 'darwin', 'windows': 'win',
          'ubuntu': 'linux', 'fedora': 'linux', 'opensuse': 'linux', 'arch': 'linux'}


def now():
    return datetime.now(timezone.utc).isoformat()


def _flow_summary():
    try:
        doc = flow.load()
        tasks = doc.get('tasks', {})
        values = list(tasks.values()) if isinstance(tasks, dict) else list(tasks)
        counts = {}
        for task in values:
            state = task.get('state') or '?'
            counts[state] = counts.get(state, 0) + 1
        recent = sorted(values, key=lambda t: t.get('updated_at') or '', reverse=True)[:10]
        return {'total': len(values), 'states': counts,
                'recent': [{'id': (t.get('id') or '')[:8], 'objective': (t.get('objective') or '')[:70],
                            'state': t.get('state'), 'attempts': t.get('attempts')} for t in recent]}
    except (OSError, ValueError, KeyError) as exc:
        return {'error': str(exc)[:120]}


def _factory_summary():
    try:
        import factory
        projects = factory.list_projects().get('projects', [])
        return {'total': len(projects),
                'projects': [{'name': p['name'], 'commit': p.get('commit')} for p in projects[:10]]}
    except (ImportError, OSError, ValueError) as exc:
        return {'error': str(exc)[:120]}


def _autonomy_summary():
    try:
        import autonomy
        state = autonomy.status()
        last = state.get('last') or {}
        steps = last.get('steps') or []
        verify = next((s for s in steps if s.get('step') == 'verify'), {})
        return {'cycles': state.get('cycles'),
                'last_ok': verify.get('ok'),
                'last_detail': verify.get('detail')}
    except (ImportError, OSError, ValueError) as exc:
        return {'error': str(exc)[:120]}


def inventory():
    try:
        director = standby.director()
    except (OSError, ValueError) as exc:
        director = {'error': str(exc)[:120]}
    return {'at': now(),
            'flow': _flow_summary(),
            'factory': _factory_summary(),
            'autonomy': _autonomy_summary(),
            'leases': lease.list_all(),
            'nodes': director.get('nodes', []),
            'resources': {'pressure': director.get('pressure'), 'disk': director.get('disk'),
                          'load': director.get('load')}}


def queue():
    """待执行 / 失败 / 需要人工的任务。"""
    rows = []
    try:
        doc = flow.load()
        tasks = doc.get('tasks', {})
        values = list(tasks.values()) if isinstance(tasks, dict) else list(tasks)
        for task in values:
            state = task.get('state')
            if state in ('FAILED', 'WAITING_APPROVAL', 'PAUSED', 'READY'):
                rows.append({'source': 'flow', 'id': (task.get('id') or '')[:8],
                             'objective': (task.get('objective') or '')[:70],
                             'state': state, 'attempts': task.get('attempts')})
    except (OSError, ValueError, KeyError):
        pass
    for l in lease.list_all().get('leases', []):
        if l.get('expired') or l.get('stale'):
            rows.append({'source': 'lease', 'id': l.get('node'), 'objective': l.get('purpose') or '',
                         'state': 'STALE' if l.get('stale') else 'EXPIRED'})
    return {'at': now(), 'count': len(rows), 'rows': rows}


def pick(kind='build', family=None, exclude=None):
    """资源感知选节点：在线 + 空闲 + 无租约 + 优先已在线的（避免上电开销）。"""
    exclude = set(exclude or [])
    candidates = []
    for node, fam in FAMILY.items():
        if node in exclude:
            continue
        if family and fam != family:
            continue
        try:
            on = standby.online(node)
            leased = lease.check(node).get('protected')
            busy_state = standby.busy(node) if on else {'busy': False}
        except (OSError, ValueError):
            on, leased, busy_state = False, False, {'busy': False}
        candidates.append({'node': node, 'family': fam, 'online': on,
                           'leased': leased, 'busy': busy_state.get('busy')})
    # 排序键（字典序，越大越好）：
    #   ideal  = 在线 + 空闲 + 无租约（可直接用）
    #   ready  = 空闲 + 无租约（离线则需上电，约 90 秒）
    #   online = 在线（同等 ready 下优先已开机，省上电开销）
    def score(c):
        ideal = 1 if (c['online'] and c['busy'] is False and not c['leased']) else 0
        ready = 1 if (c['busy'] is False and not c['leased']) else 0
        return (ideal, ready, 1 if c['online'] else 0)
    candidates.sort(key=score, reverse=True)
    best = candidates[0] if candidates else None
    if best:
        best['requires_power_on'] = not best['online']
    return {'kind': kind, 'family': family, 'pick': best, 'candidates': candidates,
            'note': '按 理想(在线+空闲+无租约) > 可用(空闲+无租约) > 在线 排序；忙碌节点排在有租约之前'}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('inventory')
    sub.add_parser('queue')
    pk = sub.add_parser('pick')
    pk.add_argument('--kind', default='build')
    pk.add_argument('--family')
    pk.add_argument('--exclude', default='')
    a = parser.parse_args(argv)
    if a.action == 'inventory':
        print(json.dumps(inventory(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'queue':
        print(json.dumps(queue(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'pick':
        excl = [x.strip() for x in a.exclude.split(',') if x.strip()]
        print(json.dumps(pick(a.kind, a.family, excl), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
