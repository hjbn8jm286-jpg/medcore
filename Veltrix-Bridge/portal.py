#!/usr/bin/env python3
"""VELTRIX Portal —— Universal Application Portal：注册/发现/启动/状态/日志/安全停止。

CLI：
  portal.py register --name demo --node ubuntu --command "sleep 120" [--gui]
  portal.py discover
  portal.py launch --name demo
  portal.py status --name demo
  portal.py logs --name demo [--lines 20]
  portal.py stop --name demo
"""
import argparse
import json
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import fabric
import nodes

STORE = Path.home() / 'Veltrix-Workspace' / 'portal' / 'apps.json'


def now():
    return datetime.now(timezone.utc).isoformat()


def load():
    if STORE.is_file():
        try:
            return json.loads(STORE.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'apps': {}}


def save(doc):
    doc['updated_at'] = now()
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    STORE.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')


def find(doc, name):
    matches = [app for app in doc['apps'].values() if app['name'] == name]
    if len(matches) == 1:
        return matches[0]
    ids = [app for app in doc['apps'].values() if app['id'].startswith(name)]
    if len(ids) == 1:
        return ids[0]
    if not matches and not ids:
        raise ValueError('应用不存在：' + name)
    raise ValueError('应用名不唯一：' + name)


def node_online(node_id):
    for entry in fabric.show().get('nodes', []):
        if entry['node'] == node_id:
            return bool(entry.get('online'))
    return False


def register(name, node, command, gui=False):
    doc = load()
    for key, existing in list(doc['apps'].items()):
        if existing.get('name') == name:
            del doc['apps'][key]
    app = {'id': uuid.uuid4().hex, 'name': name, 'node': node, 'command': command,
           'gui': bool(gui), 'created_at': now(), 'pid': None,
           'log': '/tmp/veltrix-app-' + name + '.log'}
    doc['apps'][app['id']] = app
    save(doc)
    return app


def discover():
    doc = load()
    rows = []
    for app in doc['apps'].values():
        rows.append({'id': app['id'][:8], 'name': app['name'], 'node': app['node'],
                     'command': app['command'], 'gui': app['gui'],
                     'node_online': node_online(app['node']), 'pid': app.get('pid')})
    return {'apps': rows}


def launch(name):
    doc = load()
    app = find(doc, name)
    if not node_online(app['node']):
        return {'app': app['name'], 'status': 'blocked', 'reason': '节点离线'}
    if app['node'] == 'windows':
        target = app['command']
        if '!' in target or target.startswith('Microsoft.'):
            ps = 'Start-Process explorer.exe -ArgumentList "shell:AppsFolder\\%s"' % target
        else:
            ps = 'Start-Process "%s"' % target
        result = nodes.exec_command('windows', ps, timeout=40)
        app['pid'] = None
        app['launched_at'] = now()
        save(doc)
        import time as _t
        _t.sleep(2)
        running = _verify_running(app)
        app['running'] = running
        save(doc)
        return {'app': app['name'], 'node': app['node'], 'pid': None,
                'status': 'launched' if (result['status'] == 'completed' and running) else 'failed',
                'running': running, 'detail': (result.get('output') or '')[:200]}
    wrapper = 'setsid nohup %s > %s 2>&1 < /dev/null & echo $!' % (app['command'], app['log'])
    result = nodes.exec_command(app['node'], wrapper, timeout=20)
    output = (result.get('output') or '').strip().splitlines()
    pid = output[-1].strip() if output else None
    app['pid'] = pid
    app['launched_at'] = now()
    save(doc)
    running = _verify_running(app)
    app['running'] = running
    save(doc)
    return {'app': app['name'], 'node': app['node'], 'pid': pid,
            'status': 'launched' if (result['status'] == 'completed' and running) else 'failed',
            'running': running, 'log': app['log']}


def _verify_running(app, timeout=20):
    """启动后真实检查进程是否存在（避免假阳性）。"""
    node = app['node']
    command = app.get('command') or ''
    if node == 'windows':
        exe = command.split('\'')[-1].split('/')[-1]
        if exe.endswith('.exe'):
            exe = exe[:-4]
        ps = 'Get-Process "%s" -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Id' % exe
        result = nodes.exec_command('windows', ps, timeout=timeout)
    else:
        first = command.split()[0] if command.split() else command
        result = nodes.exec_command(node, 'pgrep -f "%s" | head -1' % first, timeout=timeout)
    return bool((result.get('output') or '').strip())


def status(name):
    doc = load()
    app = find(doc, name)
    pid = app.get('pid')
    if not pid:
        return {'app': app['name'], 'running': False, 'note': '未启动'}
    command = 'ps -p %s -o pid=,etime=,command= 2>/dev/null || echo NOT_RUNNING' % pid
    result = nodes.exec_command(app['node'], command, timeout=15)
    output = (result.get('output') or '').strip()
    return {'app': app['name'], 'node': app['node'], 'pid': pid,
            'running': 'NOT_RUNNING' not in output, 'detail': output[:300]}


def logs(name, lines=20):
    doc = load()
    app = find(doc, name)
    command = 'tail -n %d %s 2>/dev/null || echo NO_LOG' % (lines, app['log'])
    result = nodes.exec_command(app['node'], command, timeout=15)
    return {'app': app['name'], 'log': app['log'],
            'output': (result.get('output') or '')[-1500:]}


def stop(name):
    doc = load()
    app = find(doc, name)
    pid = app.get('pid')
    if not pid:
        return {'app': app['name'], 'stopped': False, 'reason': '未启动'}
    # 安全停止：SIGTERM（非 -9），不强制
    result = nodes.exec_command(app['node'], 'kill %s 2>&1 && echo STOPPED' % pid, timeout=15)
    output = (result.get('output') or '').strip()
    return {'app': app['name'], 'pid': pid, 'stopped': 'STOPPED' in output, 'output': output[:200]}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    reg = sub.add_parser('register')
    reg.add_argument('--name', required=True)
    reg.add_argument('--node', required=True)
    reg.add_argument('--command', required=True)
    reg.add_argument('--gui', action='store_true')
    sub.add_parser('discover')
    for action in ('launch', 'status', 'logs', 'stop'):
        parser_ = sub.add_parser(action)
        parser_.add_argument('--name', required=True)
        if action == 'logs':
            parser_.add_argument('--lines', type=int, default=20)
    a = parser.parse_args(argv)

    if a.action == 'register':
        app = register(a.name, a.node, a.command, a.gui)
        print(json.dumps({'id': app['id'][:8], 'name': app['name'], 'node': app['node']},
                         ensure_ascii=False))
        return 0
    if a.action == 'discover':
        print(json.dumps(discover(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'launch':
        print(json.dumps(launch(a.name), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'status':
        print(json.dumps(status(a.name), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'logs':
        print(json.dumps(logs(a.name, a.lines), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'stop':
        print(json.dumps(stop(a.name), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
