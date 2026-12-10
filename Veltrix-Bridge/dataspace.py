#!/usr/bin/env python3
"""VELTRIX Data Space —— 文件索引、增量同步基线、版本冲突检测。

  dataspace.py index --project <pid>
  dataspace.py baseline --project <pid> --node ubuntu   # 记录同步基线
  dataspace.py conflict --project <pid> --node ubuntu    # 检测双向冲突
  dataspace.py verify --project <pid> --node ubuntu
"""
import argparse
import hashlib
import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import nodes
import workspace

STORE = Path.home() / 'Veltrix-Workspace' / 'dataspace'
SKIP = {'.git', '__pycache__', '.DS_Store', 'node_modules', 'build', '.build'}


def now():
    return datetime.now(timezone.utc).isoformat()


def sha256(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b''):
            digest.update(chunk)
    return digest.hexdigest()


def _project(project_id):
    path = workspace._pid_path(project_id)
    return json.loads(path.read_text(encoding='utf-8'))


def local_index(project_id):
    record = _project(project_id)
    root = Path(record['path'])
    rows = {}
    for path in root.rglob('*'):
        if not path.is_file() or any(part in SKIP for part in path.parts):
            continue
        rows[str(path.relative_to(root))] = sha256(path)
    return {'project': record['id'], 'files': len(rows), 'index': rows}


def remote_index(project_id, node):
    record = _project(project_id)
    remote_dir = '/tmp/veltrix-ws-' + record['id'][:8]
    command = ('cd %s 2>/dev/null && (command -v sha256sum >/dev/null 2>&1 && '
               'find . -type f -exec sha256sum {} \\; || find . -type f -exec shasum -a 256 {} \\;)'
               % remote_dir)
    result = nodes.exec_command(node, command, timeout=120)
    rows = {}
    for line in (result.get('output') or '').splitlines():
        parts = line.split()
        if len(parts) == 2 and len(parts[0]) == 64:
            name = parts[1][2:] if parts[1].startswith('./') else parts[1]
            rows[name] = parts[0]
    return {'node': node, 'files': len(rows), 'index': rows}


def _baseline_path(project_id, node):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    return STORE / ('%s-%s.json' % (project_id[:8], node))


def baseline(project_id, node):
    workspace.sync(project_id, node)
    remote = remote_index(project_id, node)
    record = {'project': project_id, 'node': node, 'at': now(), 'index': remote['index']}
    _baseline_path(project_id, node).write_text(json.dumps(record, ensure_ascii=False, indent=2),
                                                encoding='utf-8')
    return {'project': project_id[:8], 'node': node, 'files': remote['files'], 'at': record['at']}


def conflict(project_id, node):
    path = _baseline_path(project_id, node)
    if not path.is_file():
        return {'project': project_id[:8], 'node': node, 'conflicts': [],
                'note': '无基线，先运行 baseline'}
    base = json.loads(path.read_text(encoding='utf-8'))['index']
    local = local_index(project_id)['index']
    remote = remote_index(project_id, node)['index']
    rows = []
    for name in sorted(set(base) | set(local) | set(remote)):
        b, l, r = base.get(name), local.get(name), remote.get(name)
        if l is not None and r is not None and l != r:
            rows.append({'file': name, 'base': (b or '')[:8], 'local': l[:8], 'remote': r[:8]})
        elif b is not None and l is None and r is not None and r != b:
            rows.append({'file': name, 'kind': 'deleted_locally_modified_remotely'})
    return {'project': project_id[:8], 'node': node, 'conflicts': rows,
            'local_files': len(local), 'remote_files': len(remote)}


def verify(project_id, node):
    local = local_index(project_id)['index']
    remote = remote_index(project_id, node)['index']
    missing = [k for k in local if k not in remote]
    mismatch = [k for k in local if k in remote and local[k] != remote[k]]
    return {'project': project_id[:8], 'node': node, 'local': len(local), 'remote': len(remote),
            'missing_remote': missing[:10], 'mismatch': mismatch[:10],
            'ok': not missing and not mismatch}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    idx = sub.add_parser('index')
    idx.add_argument('--project', required=True)
    bl = sub.add_parser('baseline')
    bl.add_argument('--project', required=True)
    bl.add_argument('--node', required=True)
    cf = sub.add_parser('conflict')
    cf.add_argument('--project', required=True)
    cf.add_argument('--node', required=True)
    vf = sub.add_parser('verify')
    vf.add_argument('--project', required=True)
    vf.add_argument('--node', required=True)
    a = parser.parse_args(argv)
    if a.action == 'index':
        result = local_index(a.project)
        print(json.dumps({'project': result['project'][:8], 'files': result['files']},
                         ensure_ascii=False))
        return 0
    if a.action == 'baseline':
        print(json.dumps(baseline(a.project, a.node), ensure_ascii=False))
        return 0
    if a.action == 'conflict':
        print(json.dumps(conflict(a.project, a.node), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'verify':
        print(json.dumps(verify(a.project, a.node), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
