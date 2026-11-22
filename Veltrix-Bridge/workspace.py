#!/usr/bin/env python3
"""VELTRIX Workspace —— 分布式工作区：项目 ID + 哈希清单 + 增量同步 + 校验。

CLI：
  workspace.py create --name demo --source /path/to/project
  workspace.py snapshot --id <pid>          # 重新计算哈希，输出 added/modified/deleted
  workspace.py sync --id <pid> --node ubuntu
  workspace.py verify --id <pid> --node ubuntu
  workspace.py list
"""
import argparse
import hashlib
import json
import shutil
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace' / 'workspaces'
SKIP = {'.git', '__pycache__', 'node_modules', '.build', '.swiftpm', '.DS_Store', 'build'}


def now():
    return datetime.now(timezone.utc).isoformat()


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as handle:
        for chunk in iter(lambda: handle.read(65536), b''):
            digest.update(chunk)
    return digest.hexdigest()


def manifest(root):
    root = Path(root)
    rows = {}
    for item in root.rglob('*'):
        if not item.is_file() or any(part in SKIP for part in item.parts):
            continue
        try:
            rows[str(item.relative_to(root))] = sha256(item)
        except OSError:
            continue
    return rows


def _pid_path(pid):
    matches = [p for p in ROOT.glob('*.json') if p.stem.startswith(pid)]
    if len(matches) == 1:
        return matches[0]
    if not matches:
        raise ValueError('项目不存在：' + pid)
    raise ValueError('ID 前缀不唯一：' + pid)


def create(name, source):
    source = Path(source)
    if not source.is_dir():
        raise ValueError('源目录不存在：' + str(source))
    pid = uuid.uuid4().hex
    dest = ROOT / 'projects' / (name + '-' + pid[:8])
    ROOT.mkdir(parents=True, exist_ok=True, mode=0o700)
    shutil.copytree(source, dest, ignore=shutil.ignore_patterns(*SKIP))
    record = {'id': pid, 'name': name, 'source': str(source), 'path': str(dest),
              'created_at': now(), 'manifest': manifest(dest)}
    (ROOT / (pid + '.json')).write_text(json.dumps(record, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'id': pid, 'name': name, 'path': str(dest), 'files': len(record['manifest'])}


def snapshot(pid):
    record = json.loads(_pid_path(pid).read_text(encoding='utf-8'))
    current = manifest(record['path'])
    old = record.get('manifest', {})
    added = sorted(set(current) - set(old))
    deleted = sorted(set(old) - set(current))
    modified = sorted(name for name in set(current) & set(old) if current[name] != old[name])
    record['manifest'] = current
    record['snapshot_at'] = now()
    _pid_path(pid).write_text(json.dumps(record, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'id': record['id'], 'files': len(current), 'added': added,
            'modified': modified, 'deleted': deleted}


def _remote_hash_cmd():
    return "find . -type f -exec shasum -a 256 {} \\; 2>/dev/null || find . -type f -exec sha256sum {} \\;"


def _has_rsync(node):
    if not shutil.which('rsync'):
        return False
    try:
        result = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', node,
                                 'command -v rsync'], capture_output=True, text=True, timeout=20)
        return result.returncode == 0 and 'rsync' in (result.stdout or '')
    except (OSError, subprocess.SubprocessError):
        return False


def sync(pid, node, target=None, mode='auto'):
    """同步工作区：优先 rsync 增量，失败回退 tar 全量。"""
    record = json.loads(_pid_path(pid).read_text(encoding='utf-8'))
    source = record['path']
    remote_dir = target or ('/tmp/veltrix-ws-' + record['id'][:8])
    if mode in ('auto', 'rsync') and _has_rsync(node):
        mk = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', node,
                             'mkdir -p ' + remote_dir], capture_output=True, text=True, timeout=30)
        if mk.returncode == 0:
            rsync = subprocess.run(['rsync', '-az', '--delete',
                                    '-e', 'ssh -o BatchMode=yes -o ConnectTimeout=10',
                                    source + '/', node + ':' + remote_dir + '/'],
                                   capture_output=True, text=True, timeout=600)
            if rsync.returncode == 0:
                return {'id': record['id'], 'node': node, 'target': remote_dir,
                        'status': 'completed', 'mode': 'rsync', 'error': ''}
    archive = subprocess.run(['tar', '-C', source, '-czf', '-',
                              '--exclude=.git', '--exclude=__pycache__', '.'],
                             capture_output=True, timeout=180)
    if archive.returncode != 0:
        raise ValueError('打包失败')
    remote = ('rm -rf %s && mkdir -p %s && tar -xzf - -C %s' % (remote_dir, remote_dir, remote_dir))
    result = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', node, remote],
                            input=archive.stdout, capture_output=True, timeout=300)
    return {'id': record['id'], 'node': node, 'target': remote_dir,
            'status': 'completed' if result.returncode == 0 else 'failed',
            'mode': 'tar',
            'error': result.stderr.decode('utf-8', 'ignore')[-300:] if result.returncode else ''}


def verify(pid, node, target=None):
    record = json.loads(_pid_path(pid).read_text(encoding='utf-8'))
    remote_dir = target or ('/tmp/veltrix-ws-' + record['id'][:8])
    command = 'cd %s && %s' % (remote_dir, _remote_hash_cmd())
    result = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', node, command],
                            capture_output=True, text=True, timeout=300)
    remote = {}
    for line in (result.stdout or '').splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0].startswith(tuple('0123456789abcdef')):
            name = parts[1]
            if name.startswith('./'):
                name = name[2:]
            remote[name] = parts[0]
    local = record.get('manifest', {})
    missing = sorted(set(local) - set(remote))
    extra = sorted(set(remote) - set(local))
    mismatch = sorted(name for name in set(local) & set(remote) if local[name] != remote[name])
    return {'id': record['id'], 'node': node, 'target': remote_dir,
            'matched': len(set(local) & set(remote)) - len(mismatch),
            'missing': missing[:10], 'extra': extra[:10], 'mismatch': mismatch[:10],
            'ok': not (missing or mismatch)}


def list_projects():
    ROOT.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for path in sorted(ROOT.glob('*.json')):
        try:
            data = json.loads(path.read_text(encoding='utf-8'))
            rows.append({'id': data['id'][:8], 'name': data['name'],
                         'files': len(data.get('manifest', {})),
                         'path': data.get('path')})
        except (OSError, ValueError):
            continue
    return {'projects': rows}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    create_p = sub.add_parser('create')
    create_p.add_argument('--name', required=True)
    create_p.add_argument('--source', required=True)
    snap_p = sub.add_parser('snapshot')
    snap_p.add_argument('--id', required=True)
    sync_p = sub.add_parser('sync')
    sync_p.add_argument('--id', required=True)
    sync_p.add_argument('--node', required=True)
    sync_p.add_argument('--target')
    verify_p = sub.add_parser('verify')
    verify_p.add_argument('--id', required=True)
    verify_p.add_argument('--node', required=True)
    verify_p.add_argument('--target')
    sub.add_parser('list')
    a = parser.parse_args(argv)

    if a.action == 'create':
        print(json.dumps(create(a.name, a.source), ensure_ascii=False))
        return 0
    if a.action == 'snapshot':
        print(json.dumps(snapshot(a.id), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'sync':
        print(json.dumps(sync(a.id, a.node, a.target), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'verify':
        print(json.dumps(verify(a.id, a.node, a.target), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'list':
        print(json.dumps(list_projects(), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
