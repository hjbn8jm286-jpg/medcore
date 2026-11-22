#!/usr/bin/env python3
"""VELTRIX Phoenix —— 故障检测、备份、恢复验证。

  phoenix.py monitor
  phoenix.py backup --tag daily [--dest <dir>]
  phoenix.py verify --tag daily
  phoenix.py restore --tag daily --to <dir>
  phoenix.py backups
  phoenix.py resurrect --task <id>
"""
import argparse
import hashlib
import json
import os
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import flow
import nodes
import pool
import resources

HOME = Path.home()
WORK = HOME / 'Veltrix-Workspace'
BACKUPS = WORK / 'backups'

SOURCES = [
    ('bridge', Path.home() / 'Documents/ChatGPT/MedCore/Veltrix-Bridge'),
    ('configs', WORK / 'configs'),
    ('vault', WORK / 'vault'),
    ('factory', WORK / 'factory'),
    ('reports', WORK / 'reports'),
]
SKIP = {'.git', '__pycache__', '.DS_Store', 'node_modules', 'build', '.build'}


def now():
    return datetime.now(timezone.utc).isoformat()


def sha256(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b''):
            digest.update(chunk)
    return digest.hexdigest()


def monitor():
    health = {}
    try:
        health['nodes'] = pool.status()
    except (OSError, ValueError) as exc:
        health['nodes'] = {'error': str(exc)[:120]}
    try:
        health['resources'] = resources.gate()
    except (OSError, ValueError) as exc:
        health['resources'] = {'error': str(exc)[:120]}
    try:
        doc = flow.load()
        tasks = doc.get('tasks', {})
        values = list(tasks.values()) if isinstance(tasks, dict) else list(tasks)
        counts = {}
        for task in values:
            counts[task.get('state')] = counts.get(task.get('state', '?'), 0) + 1
        health['flow'] = {'total': len(values), 'states': counts}
    except (OSError, ValueError) as exc:
        health['flow'] = {'error': str(exc)[:120]}
    latest = sorted(BACKUPS.glob('*/manifest.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:1]
    health['backup'] = {'last': latest[0].parent.name} if latest else {'last': None}
    health['sampled_at'] = now()
    return health


def _previous_manifest(tag):
    path = BACKUPS / tag / 'manifest.json'
    if path.is_file():
        try:
            return json.loads(path.read_text(encoding='utf-8')).get('manifest', {})
        except (OSError, ValueError):
            pass
    return {}


def ping(node, max_attempts=3, backoff=1.0):
    """有限次数的 SSH 可达性重连；每次尝试记录时间与结果，超限即失败（不无限重试）。"""
    import time as _t
    attempts = []
    for attempt in range(1, max_attempts + 1):
        result = nodes.exec_command(node, 'echo PHOENIX_OK', timeout=15)
        ok = result.get('status') == 'completed' and 'PHOENIX_OK' in (result.get('output') or '')
        attempts.append({'attempt': attempt, 'ok': ok, 'at': now(),
                         'detail': (result.get('output') or result.get('error') or '')[:80]})
        if ok:
            return {'node': node, 'ok': True, 'attempts': attempts,
                    'note': '重连成功（第 %d 次）' % attempt}
        if attempt < max_attempts:
            _t.sleep(backoff * attempt)
    return {'node': node, 'ok': False, 'attempts': attempts,
            'diagnosis': '连续 %d 次不可达，已停止重试' % max_attempts}


def backup(tag, dest=None):
    target = Path(dest) if dest else (BACKUPS / tag)
    target.mkdir(parents=True, exist_ok=True, mode=0o700)
    previous = _previous_manifest(tag)
    manifest, copied, skipped = {}, 0, 0
    for group, source in SOURCES:
        if not source.is_dir():
            continue
        for path in source.rglob('*'):
            if not path.is_file() or any(part in SKIP for part in path.parts):
                continue
            key = group + '/' + str(path.relative_to(source))
            digest = sha256(path)
            manifest[key] = digest
            out = target / key
            if previous.get(key) == digest and out.is_file():
                skipped += 1
                continue
            out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, out)
            copied += 1
    record = {'tag': tag, 'created_at': now(), 'files': len(manifest),
              'copied': copied, 'unchanged': skipped, 'manifest': manifest,
              'mode': 'incremental' if previous else 'full'}
    (target / 'manifest.json').write_text(json.dumps(record, ensure_ascii=False, indent=2),
                                          encoding='utf-8')
    return {'tag': tag, 'dest': str(target), 'files': len(manifest),
            'copied': copied, 'unchanged': skipped, 'verify': verify(tag)}


def verify(tag, dest=None):
    target = Path(dest) if dest else (BACKUPS / tag)
    path = target / 'manifest.json'
    if not path.is_file():
        raise ValueError('备份不存在：' + str(target))
    record = json.loads(path.read_text(encoding='utf-8'))
    missing, corrupt = [], []
    for key, expected in record.get('manifest', {}).items():
        out = target / key
        if not out.is_file():
            missing.append(key)
            continue
        if sha256(out) != expected:
            corrupt.append(key)
    ok = not missing and not corrupt
    return {'tag': tag, 'files': len(record.get('manifest', {})), 'ok': ok,
            'missing': missing[:10], 'corrupt': corrupt[:10]}


def restore(tag, to, dest=None):
    source = Path(dest) if dest else (BACKUPS / tag)
    target = Path(to).expanduser()
    target.mkdir(parents=True, exist_ok=True)
    record = json.loads((source / 'manifest.json').read_text(encoding='utf-8'))
    restored, failed = 0, []
    for key, expected in record.get('manifest', {}).items():
        src = source / key
        if not src.is_file():
            failed.append(key)
            continue
        dst = target / key
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
        if sha256(dst) == expected:
            restored += 1
        else:
            failed.append(key)
    return {'tag': tag, 'to': str(target), 'restored': restored,
            'failed': failed[:10], 'ok': not failed, 'total': len(record.get('manifest', {}))}


def backup_list():
    BACKUPS.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for path in sorted(BACKUPS.glob('*/manifest.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:20]:
        try:
            data = json.loads(path.read_text(encoding='utf-8'))
            rows.append({'tag': data.get('tag'), 'created_at': data.get('created_at'),
                         'files': data.get('files'), 'mode': data.get('mode')})
        except (OSError, ValueError):
            continue
    return {'backups': rows}


def resurrect(task_id):
    doc = flow.load()
    index = flow.find_task(doc, task_id)
    tasks = doc['tasks']
    task = tasks[index] if isinstance(tasks, list) else tasks[index]
    state = task.get('state')
    if state not in ('FAILED', 'PAUSED', 'RUNNING', 'READY'):
        return {'task': task_id[:8], 'state': state, 'resurrectable': False,
                'reason': '状态无需恢复'}
    return {'task': task_id[:8], 'state': state, 'resurrectable': True,
            'has_output': bool(task.get('output')),
            'attempts': task.get('attempts', 0),
            'note': '恢复前需确认任务幂等；非幂等任务禁止自动重放'}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('monitor')
    pg = sub.add_parser('ping')
    pg.add_argument('--node', required=True)
    pg.add_argument('--max', type=int, default=3)
    b = sub.add_parser('backup')
    b.add_argument('--tag', required=True)
    b.add_argument('--dest')
    v = sub.add_parser('verify')
    v.add_argument('--tag', required=True)
    v.add_argument('--dest')
    r = sub.add_parser('restore')
    r.add_argument('--tag', required=True)
    r.add_argument('--to', required=True)
    r.add_argument('--dest')
    sub.add_parser('backups')
    res = sub.add_parser('resurrect')
    res.add_argument('--task', required=True)
    a = parser.parse_args(argv)
    if a.action == 'monitor':
        print(json.dumps(monitor(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'ping':
        print(json.dumps(ping(a.node, a.max), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'backup':
        print(json.dumps(backup(a.tag, a.dest), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'verify':
        print(json.dumps(verify(a.tag, a.dest), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'restore':
        print(json.dumps(restore(a.tag, a.to, a.dest), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'backups':
        print(json.dumps(backup_list(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'resurrect':
        print(json.dumps(resurrect(a.task), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
