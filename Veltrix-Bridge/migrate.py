#!/usr/bin/env python3
"""VELTRIX Migrate —— 跨节点任务迁移：同步 → 执行 → 检查点 → 迁移重跑 → 产物校验。

CLI：
  migrate.py run --project <pid> --command "..." --node ubuntu
  migrate.py move --task <id> --to fedora
  migrate.py show --task <id>
  migrate.py list
"""
import argparse
import json
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import nodes
import workspace

STORE = Path.home() / 'Veltrix-Workspace' / 'migrations'
SKIP = {'.git', '__pycache__', 'node_modules', '.build', '.swiftpm', '.DS_Store', 'build'}


def now():
    return datetime.now(timezone.utc).isoformat()


def _load(path):
    return json.loads(path.read_text(encoding='utf-8'))


def _save(record):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    (STORE / (record['id'] + '.json')).write_text(
        json.dumps(record, ensure_ascii=False, indent=2), encoding='utf-8')


def _find(task_id):
    matches = [p for p in STORE.glob('*.json') if p.stem.startswith(task_id)]
    if len(matches) != 1:
        raise ValueError('任务不存在或不唯一：' + task_id)
    return _load(matches[0])


def _remote_hashes(node, remote_dir):
    command = ('cd %s 2>/dev/null && (command -v sha256sum >/dev/null 2>&1 && '
               'find . -type f -exec sha256sum {} \\; || find . -type f -exec shasum -a 256 {} \\;)') % remote_dir
    result = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', node, command],
                            capture_output=True, text=True, timeout=120)
    rows = {}
    for line in (result.stdout or '').splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0].startswith(tuple('0123456789abcdef')):
            name = parts[1][2:] if parts[1].startswith('./') else parts[1]
            rows[name] = parts[0]
    return rows


def run(project_id, command, node, timeout=180):
    """在节点上执行任务，生成检查点（输出 + 产物哈希）。"""
    project = workspace.workspace.load(workspace._pid_path(project_id)) if False else None
    workspace.sync(project_id, node)
    remote_dir = '/tmp/veltrix-ws-' + _project_id(project_id)[:8]
    full = 'cd %s && %s' % (remote_dir, command)
    result = nodes.exec_command(node, full, timeout=timeout)
    record = {'id': uuid.uuid4().hex, 'project': _project_id(project_id),
              'command': command, 'node': node, 'created_at': now(),
              'output': (result.get('output') or '')[-2000:],
              'exit': result.get('exit_code'),
              'status': 'completed' if result['status'] == 'completed' else 'failed',
              'checkpoint': {'remote_dir': remote_dir,
                             'artifacts': _remote_hashes(node, remote_dir)}}
    _save(record)
    return {'task': record['id'], 'node': node, 'status': record['status'],
            'exit': record['exit'], 'artifacts': len(record['checkpoint']['artifacts'])}


def _project_id(project_id):
    path = workspace._pid_path(project_id)
    return json.loads(path.read_text(encoding='utf-8'))['id']


def move(task_id, to_node, timeout=180):
    """把任务迁移到另一节点：同步 → 重跑 → 对比产物哈希。"""
    record = _find(task_id)
    project_id = record['project']
    workspace.sync(project_id, to_node)
    remote_dir = '/tmp/veltrix-ws-' + project_id[:8]
    full = 'cd %s && %s' % (remote_dir, record['command'])
    result = nodes.exec_command(to_node, full, timeout=timeout)
    artifacts = _remote_hashes(to_node, remote_dir)
    before = record['checkpoint']['artifacts']
    same = {name: (before.get(name) == artifacts.get(name)) for name in sorted(set(before) | set(artifacts))}
    migration = {'id': uuid.uuid4().hex, 'task': record['id'],
                 'from': record['node'], 'to': to_node, 'at': now(),
                 'output': (result.get('output') or '')[-2000:],
                 'exit': result.get('exit_code'),
                 'status': 'completed' if result['status'] == 'completed' else 'failed',
                 'artifacts_match': all(same.values()) if same else False,
                 'artifact_diff': {k: v for k, v in same.items() if not v}}
    record.setdefault('migrations', []).append(migration)
    record['checkpoint'] = {'remote_dir': remote_dir, 'artifacts': artifacts,
                            'source_node': to_node}
    _save(record)
    return {'task': record['id'], 'from': migration['from'], 'to': to_node,
            'status': migration['status'], 'exit': migration['exit'],
            'artifacts_match': migration['artifacts_match'],
            'artifact_diff': migration['artifact_diff'],
            'migration': migration['id']}


def show(task_id):
    return _find(task_id)


def list_tasks():
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for path in sorted(STORE.glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:20]:
        try:
            data = _load(path)
            rows.append({'id': data['id'][:8], 'node': data['node'], 'status': data['status'],
                         'command': data['command'][:40],
                         'migrations': len(data.get('migrations', []))})
        except (OSError, ValueError):
            continue
    return {'tasks': rows}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    run_p = sub.add_parser('run')
    run_p.add_argument('--project', required=True)
    run_p.add_argument('--command', required=True)
    run_p.add_argument('--node', required=True)
    run_p.add_argument('--timeout', type=int, default=180)
    move_p = sub.add_parser('move')
    move_p.add_argument('--task', required=True)
    move_p.add_argument('--to', required=True)
    move_p.add_argument('--timeout', type=int, default=180)
    show_p = sub.add_parser('show')
    show_p.add_argument('--task', required=True)
    sub.add_parser('list')
    a = parser.parse_args(argv)

    if a.action == 'run':
        print(json.dumps(run(a.project, a.command, a.node, a.timeout), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'move':
        print(json.dumps(move(a.task, a.to, a.timeout), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'show':
        print(json.dumps(show(a.task), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'list':
        print(json.dumps(list_tasks(), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
