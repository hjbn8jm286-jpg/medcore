#!/usr/bin/env python3
"""VELTRIX Desktop —— 智能工作空间：保存/恢复「系统 + 应用 + 项目」状态。

CLI：
  desktop.py save --name morning
  desktop.py list
  desktop.py show --name morning
  desktop.py restore --name morning      # 恢复：检查节点 + 重启动已注册应用
"""
import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import apps
import fabric
import portal
import workspace

STORE = Path.home() / 'Veltrix-Workspace' / 'desktop'


def now():
    return datetime.now(timezone.utc).isoformat()


def save(name):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    registry = fabric.show()
    state = {
        'name': name,
        'saved_at': now(),
        'online_nodes': [n['node'] for n in registry.get('nodes', []) if n.get('online')],
        'apps': portal.discover().get('apps', []),
        'projects': workspace.list_projects().get('projects', []),
    }
    path = STORE / (name + '.json')
    path.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'name': name, 'path': str(path), 'nodes': len(state['online_nodes']),
            'apps': len(state['apps']), 'projects': len(state['projects'])}


def _load(name):
    path = STORE / (name + '.json')
    if not path.is_file():
        raise ValueError('工作空间不存在：' + name)
    return json.loads(path.read_text(encoding='utf-8'))


def list_workspaces():
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for path in sorted(STORE.glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:20]:
        try:
            data = json.loads(path.read_text(encoding='utf-8'))
            rows.append({'name': data['name'], 'saved_at': data.get('saved_at'),
                         'nodes': len(data.get('online_nodes', [])),
                         'apps': len(data.get('apps', []))})
        except (OSError, ValueError):
            continue
    return {'workspaces': rows}


def restore(name, launch=True):
    state = _load(name)
    registry = {n['node']: n.get('online') for n in fabric.show().get('nodes', [])}
    missing = [node for node in state.get('online_nodes', []) if not registry.get(node)]
    launched = []
    errors = []
    if launch:
        for app in state.get('apps', []):
            if app.get('node') in missing:
                errors.append({'app': app['name'], 'reason': '节点离线'})
                continue
            try:
                result = portal.launch(app['name'])
                launched.append({'app': app['name'], 'status': result.get('status')})
            except (OSError, ValueError, KeyError) as exc:
                errors.append({'app': app.get('name'), 'error': str(exc)[:120]})
    return {'name': name, 'saved_at': state.get('saved_at'),
            'missing_nodes': missing, 'launched': launched, 'errors': errors,
            'note': '不强制关闭用户正在使用的虚拟机'}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    save_p = sub.add_parser('save')
    save_p.add_argument('--name', required=True)
    sub.add_parser('list')
    show_p = sub.add_parser('show')
    show_p.add_argument('--name', required=True)
    restore_p = sub.add_parser('restore')
    restore_p.add_argument('--name', required=True)
    restore_p.add_argument('--no-launch', action='store_true')
    a = parser.parse_args(argv)
    if a.action == 'save':
        print(json.dumps(save(a.name), ensure_ascii=False))
        return 0
    if a.action == 'list':
        print(json.dumps(list_workspaces(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'show':
        print(json.dumps(_load(a.name), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'restore':
        print(json.dumps(restore(a.name, not a.no_launch), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
