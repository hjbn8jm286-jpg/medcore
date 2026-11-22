#!/usr/bin/env python3
"""VELTRIX Pool —— 弹性节点池：按意图挑在线节点，并给出「需要启动哪些节点」的建议。

CLI：
  pool.py status
  pool.py pick --intent diagnose
  pool.py scale --intent test
"""
import argparse
import json
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import cognitive
import nodes

FAMILY_FOR = {
    'develop': ('darwin', 'linux', 'windows'),
    'fix': ('darwin', 'linux', 'windows'),
    'review': ('darwin', 'linux'),
    'analyze': ('darwin', 'linux'),
    'build': ('linux', 'darwin'),
    'test': ('linux', 'darwin'),
    'diagnose': ('linux', 'darwin', 'windows'),
    'netcheck': ('linux', 'darwin'),
    'logcheck': ('linux', 'darwin'),
    'archive': ('linux', 'darwin'),
}


def status():
    systems = nodes.discover()
    rows = []
    for node in systems:
        if node['id'] == 'network':
            continue
        rows.append({'node': node['id'], 'family': node['family'],
                     'online': bool(node['online']),
                     'capabilities': node['capabilities']})
    online = [r for r in rows if r['online']]
    return {'pool': rows, 'online': len(online), 'total': len(rows)}


def pick(intent='diagnose'):
    factory = cognitive.INTENTS.get(intent)
    preferred = list(factory['systems']) if factory else []
    systems = {n['id']: n for n in nodes.discover() if n['id'] != 'network'}
    allowed = FAMILY_FOR.get(intent, ('linux', 'darwin', 'windows'))
    for name in preferred:
        node = systems.get(name)
        if node and node['online'] and node['family'] in allowed:
            return {'intent': intent, 'node': name, 'reason': '首选在线'}
    for name, node in systems.items():
        if node['online'] and node['family'] in allowed:
            return {'intent': intent, 'node': name, 'reason': '回退到首个在线可用节点'}
    return {'intent': intent, 'node': None, 'reason': '没有在线可用节点'}


def scale(intent='test'):
    factory = cognitive.INTENTS.get(intent)
    preferred = list(factory['systems']) if factory else []
    systems = {n['id']: n for n in nodes.discover() if n['id'] != 'network'}
    missing = [name for name in preferred if name in systems and not systems[name]['online']]
    return {'intent': intent, 'preferred': preferred, 'needs_start': missing,
            'note': '离线节点需在 UTM/Parallels 手动启动（不自动开 VM，避免内存压力）'}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('status')
    pick_p = sub.add_parser('pick')
    pick_p.add_argument('--intent', default='diagnose')
    scale_p = sub.add_parser('scale')
    scale_p.add_argument('--intent', default='test')
    a = parser.parse_args(argv)
    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'pick':
        print(json.dumps(pick(a.intent), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'scale':
        print(json.dumps(scale(a.intent), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
