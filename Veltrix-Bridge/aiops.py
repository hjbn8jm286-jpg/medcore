#!/usr/bin/env python3
"""VELTRIX Operator —— 三 AI 桌面受控操作（权限闸门 + 审计 + 一键停止）。

CLI：
  operator.py launch --app notepad --ai claude
  operator.py stop --app notepad --ai claude
  operator.py stop-all [--ai claude]
  operator.py history [--limit 20]
"""
import argparse
import json
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import policy
import portal


def _gate(ai, tool):
    check = policy.tool_allowed(ai, tool)
    if not check['allowed']:
        policy.audit({'kind': 'desktop_denied', 'tool': tool, 'ai': ai, 'reason': check['reason']})
    return check


def launch(app_name, ai='claude'):
    check = _gate(ai, 'desktop_launch')
    if not check['allowed']:
        return {'ok': False, 'app': app_name, 'ai': ai, 'reason': check['reason']}
    try:
        result = portal.launch(app_name)
    except (OSError, ValueError, KeyError) as exc:
        policy.audit({'kind': 'desktop_launch', 'app': app_name, 'ai': ai, 'status': 'error',
                      'error': str(exc)[:120]})
        return {'ok': False, 'app': app_name, 'ai': ai, 'error': str(exc)[:160]}
    policy.audit({'kind': 'desktop_launch', 'app': app_name, 'ai': ai,
                  'status': result.get('status'), 'running': result.get('running')})
    return {'ok': result.get('status') == 'launched', 'app': app_name, 'ai': ai,
            'status': result.get('status'), 'running': result.get('running'),
            'node': result.get('node'), 'pid': result.get('pid')}


def stop(app_name, ai='claude'):
    check = _gate(ai, 'desktop_stop')
    if not check['allowed']:
        return {'ok': False, 'app': app_name, 'ai': ai, 'reason': check['reason']}
    try:
        result = portal.stop(app_name)
    except (OSError, ValueError, KeyError) as exc:
        return {'ok': False, 'app': app_name, 'ai': ai, 'error': str(exc)[:160]}
    policy.audit({'kind': 'desktop_stop', 'app': app_name, 'ai': ai,
                  'stopped': result.get('stopped')})
    return {'ok': bool(result.get('stopped')), 'app': app_name, 'ai': ai,
            'stopped': result.get('stopped'), 'pid': result.get('pid')}


def stop_all(ai='claude'):
    """一键停止：停止全部由 AI 启动过且仍在运行的应用。"""
    stopped, errors = [], []
    for app in portal.discover().get('apps', []):
        if not app.get('pid'):
            continue
        try:
            result = stop(app['name'], ai)
            if result.get('ok'):
                stopped.append(app['name'])
            else:
                errors.append({'app': app['name'], 'reason': result.get('reason') or result.get('error')})
        except (OSError, ValueError, KeyError) as exc:
            errors.append({'app': app['name'], 'error': str(exc)[:100]})
    policy.audit({'kind': 'desktop_stop_all', 'ai': ai, 'stopped': stopped})
    return {'stopped': stopped, 'errors': errors}


def history(limit=20):
    rows = [row for row in policy.tail(400)
            if str(row.get('kind', '')).startswith('desktop_')]
    return {'count': len(rows), 'rows': rows[-limit:]}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    l = sub.add_parser('launch')
    l.add_argument('--app', required=True)
    l.add_argument('--ai', default='claude')
    s = sub.add_parser('stop')
    s.add_argument('--app', required=True)
    s.add_argument('--ai', default='claude')
    sa = sub.add_parser('stop-all')
    sa.add_argument('--ai', default='claude')
    h = sub.add_parser('history')
    h.add_argument('--limit', type=int, default=20)
    a = parser.parse_args(argv)
    if a.action == 'launch':
        print(json.dumps(launch(a.app, a.ai), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'stop':
        print(json.dumps(stop(a.app, a.ai), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'stop-all':
        print(json.dumps(stop_all(a.ai), ensure_ascii=False, indent=2))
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
