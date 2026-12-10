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
import subprocess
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


PRLCTL = '/Applications/Parallels Desktop.app/Contents/MacOS/prlctl'
UTMCTL = '/Applications/UTM.app/Contents/MacOS/utmctl'


FAULTS = {
    'network': {'name': '临时网络中断', 'detect': 'SSH 超时/连接重置', 'risk': 'low',
                'auto': True, 'max_retry': 3, 'action': 'ping 重连',
                'escalate': '标记节点离线，跳过该节点继续其他任务'},
    'ai_timeout': {'name': 'AI 调用超时', 'detect': 'adapter status=timed_out', 'risk': 'low',
                   'auto': True, 'max_retry': 2, 'action': '换 provider 重试',
                   'escalate': '降级为人工/延后'},
    'ai_quota': {'name': 'AI 额度耗尽', 'detect': 'insufficient quota / 403', 'risk': 'medium',
                 'auto': True, 'max_retry': 1, 'action': '切备用 AI（deepseek↔claude）',
                 'escalate': '暂停 AI 任务，保留队列'},
    'task_failure': {'name': '任务执行失败', 'detect': 'Flow state=FAILED', 'risk': 'low',
                     'auto': True, 'max_retry': 3, 'action': 'auto-retry（仅可恢复错误）',
                     'escalate': '标记 FAILED 并出诊断'},
    'build_failure': {'name': '构建失败', 'detect': 'buildmatrix 退出码非 0', 'risk': 'low',
                      'auto': True, 'max_retry': 2, 'action': 'repair 流水线',
                      'escalate': '诊断 + 人工介入'},
    'transfer_failure': {'name': '文件传输失败', 'detect': 'sha256 不匹配 / scp 失败', 'risk': 'low',
                         'auto': True, 'max_retry': 3, 'action': '重新同步',
                         'escalate': '标记数据不完整，禁止继续'},
    'vm_crash': {'name': '虚拟机意外退出', 'detect': 'QEMU 进程消失 / 节点不可达', 'risk': 'medium',
                 'auto': False, 'max_retry': 1, 'action': '需用户确认后重启 VM',
                 'escalate': '只在用户确认时重启'},
    'resource_low': {'name': '资源不足', 'detect': 'swap>75% / free<15%', 'risk': 'medium',
                     'auto': True, 'max_retry': 0, 'action': '暂停新任务，降并发',
                     'escalate': '拒绝新任务直到恢复'},
    'data_corrupt': {'name': '数据完整性错误', 'detect': '备份 verify corrupt 非空', 'risk': 'high',
                     'auto': False, 'max_retry': 1, 'action': '从源重建备份',
                     'escalate': '告警，禁止用损坏备份恢复'},
    'boot_failure': {'name': '系统启动失败', 'detect': '节点长时间不可达且 VM 在运行', 'risk': 'high',
                     'auto': False, 'max_retry': 0, 'action': '需人工排查',
                     'escalate': '停止自动重试，出报告'},
}


def classify_fault(text):
    low = (text or '').lower()
    if 'insufficient quota' in low or 'remaining quota' in low:
        return 'ai_quota'
    if 'timed out' in low or 'timeout' in low:
        return 'ai_timeout'
    if 'connection reset' in low or 'operation timed out' in low or 'no route' in low:
        return 'network'
    if 'sha256' in low or 'hash' in low or 'corrupt' in low:
        return 'data_corrupt'
    if 'py_compile' in low or 'build' in low:
        return 'build_failure'
    if 'scp' in low or 'transfer' in low:
        return 'transfer_failure'
    if 'swap' in low or 'memory' in low:
        return 'resource_low'
    return 'task_failure'


DR_ROOT = WORK / 'dr'


def _external_volumes():
    root = Path('/Volumes')
    if not root.is_dir():
        return []
    return [str(p) for p in root.iterdir() if p.is_dir() and p.name != 'Macintosh HD']


def disaster(tag, dest=None):
    """构建灾难恢复包：加密备份 + 密钥 + 恢复脚本；无外置介质时明确标注非 DR。"""
    DR_ROOT.mkdir(parents=True, exist_ok=True, mode=0o700)
    bundle = DR_ROOT / ('dr-' + tag)
    bundle.mkdir(parents=True, exist_ok=True, mode=0o700)
    sealed = seal(tag, dest)
    import shutil as _sh
    sealed_src = Path(sealed['sealed'])
    sealed_copy = bundle / sealed_src.name
    _sh.copy2(sealed_src, sealed_copy)
    key_copy = bundle / 'RESTORE-KEY.txt'
    key_copy.write_text(_vault_key().read_text(encoding='utf-8') + '\n', encoding='utf-8')
    key_copy.chmod(0o600)
    script = bundle / 'restore.sh'
    script.write_text('#!/bin/sh\nset -e\nTARGET="${1:-./restored}"\nmkdir -p "$TARGET"\nopenssl enc -d -aes-256-cbc -pbkdf2 -pass file:./RESTORE-KEY.txt < %s | tar -xzf - -C "$TARGET"\n' % sealed_copy.name,
                      encoding='utf-8')
    script.chmod(0o755)
    snap = subprocess.run(['tmutil', 'localsnapshot'], capture_output=True, text=True, timeout=120)
    snapshot_created = snap.returncode == 0
    volumes = _external_volumes()
    bundle.joinpath('MANIFEST.json').write_text(json.dumps(
        {'tag': tag, 'created_at': now(), 'sealed': sealed_copy.name, 'encrypted': True,
         'apfs_snapshot': snapshot_created, 'external_volumes': volumes,
         'disaster_recovery': bool(volumes)}, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'tag': tag, 'bundle': str(bundle), 'sha256': sha256(sealed_copy),
            'apfs_snapshot': snapshot_created, 'external_volumes': volumes,
            'disaster_recovery_ready': bool(volumes),
            'note': ('已检测到外部介质，可复制到外部实现灾难恢复' if volumes
                     else '无外部介质：本包仍是本机备份，设备损坏不可恢复；请复制到外部磁盘/NAS')}


def faults():
    return {'faults': FAULTS, 'note': '所有恢复动作有最大重试上限；high 风险类不自动执行'}


def probe_snapshots():
    """只读探测三平台真实快照能力，不创建任何快照。"""
    result = {'sampled_at': now()}
    if os.path.isfile(PRLCTL):
        listing = subprocess.run([PRLCTL, 'list', '-a'], capture_output=True, text=True, timeout=20)
        vms = [line.split(None, 3)[-1].strip() for line in (listing.stdout or '').splitlines()[1:] if line.strip()]
        result['parallels'] = {'cli': PRLCTL, 'usable': listing.returncode == 0,
                               'snapshot_cmd': 'prlctl snapshot <ID> -n <name>',
                               'vms': vms[:5]}
    else:
        result['parallels'] = {'cli': None, 'usable': False, 'alternative': '未安装 Parallels CLI'}
    if os.path.isfile(UTMCTL):
        try:
            probe = subprocess.run([UTMCTL, 'list'], capture_output=True, text=True, timeout=15)
            usable = probe.returncode == 0
            detail = (probe.stdout + probe.stderr)[:160]
        except (OSError, subprocess.SubprocessError) as exc:
            usable, detail = False, str(exc)[:160]
        result['utm'] = {'cli': UTMCTL, 'usable': usable,
                         'snapshot_cmd': 'utmctl snapshot <subcommand>',
                         'detail': detail,
                         'alternative': '隔离验证走 workspace+备份；正式 VM 回滚需用户确认'}
    else:
        result['utm'] = {'cli': None, 'usable': False}
    result['virtualbuddy'] = {'cli': None, 'usable': False,
                              'alternative': 'VirtualBuddy 无 CLI 快照；用 Backup Vault + APFS 快照'}
    return result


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
            # 必须同时校验「备份副本」本身，否则损坏的副本永远不会被修复
            if previous.get(key) == digest and out.is_file() and sha256(out) == digest:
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


def _vault_key():
    key = BACKUPS / '.vault-key'
    if not key.is_file():
        BACKUPS.mkdir(parents=True, exist_ok=True, mode=0o700)
        key.write_text(os.urandom(32).hex(), encoding='utf-8')
        key.chmod(0o600)
    return key


def seal(tag, dest=None):
    """把备份目录加密成单个 .tar.gz.enc（AES-256-CBC + PBKDF2），manifest 保留明文哈希。"""
    source = Path(dest) if dest else (BACKUPS / tag)
    if not (source / 'manifest.json').is_file():
        raise ValueError('备份不存在：' + str(source))
    sealed = source.parent / (tag + '.tar.gz.enc')
    tar = subprocess.run(['tar', '-C', str(source), '-czf', '-', '.'], capture_output=True, timeout=600)
    if tar.returncode != 0:
        raise ValueError('打包失败')
    enc = subprocess.run(['openssl', 'enc', '-aes-256-cbc', '-pbkdf2', '-salt',
                          '-pass', 'file:' + str(_vault_key())],
                         input=tar.stdout, capture_output=True, timeout=600)
    if enc.returncode != 0:
        raise ValueError('加密失败')
    sealed.write_bytes(enc.stdout)
    return {'tag': tag, 'sealed': str(sealed), 'bytes': len(enc.stdout),
            'sha256': sha256(sealed), 'note': '密钥文件在 backups/.vault-key（0600），丢失无法解密'}


def unseal(tag, to, sealed_path=None):
    """解密 .tar.gz.enc 并解包到目标目录。"""
    sealed = Path(sealed_path) if sealed_path else (BACKUPS / (tag + '.tar.gz.enc'))
    if not sealed.is_file():
        raise ValueError('加密备份不存在：' + str(sealed))
    dec = subprocess.run(['openssl', 'enc', '-d', '-aes-256-cbc', '-pbkdf2',
                          '-pass', 'file:' + str(_vault_key())],
                         input=sealed.read_bytes(), capture_output=True, timeout=600)
    if dec.returncode != 0:
        raise ValueError('解密失败（密钥不匹配或文件损坏）')
    target = Path(to).expanduser()
    target.mkdir(parents=True, exist_ok=True)
    untar = subprocess.run(['tar', '-xzf', '-', '-C', str(target)], input=dec.stdout,
                           capture_output=True, timeout=600)
    if untar.returncode != 0:
        raise ValueError('解包失败')
    return {'tag': tag, 'to': str(target), 'ok': True}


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


def resurrect(task_id, apply=False):
    """检查任务可恢复性；--apply 时按 objective 里的节点/命令重放（非幂等禁止）。"""
    import re as _re
    doc = flow.load()
    index = flow.find_task(doc, task_id)
    tasks = doc['tasks']
    task = tasks[index]
    state = task.get('state')
    irreversible = str(task.get('irreversible', 'False')).lower() == 'true'
    objective = task.get('objective') or ''
    info = {'task': task_id[:8], 'state': state, 'irreversible': irreversible,
            'attempts': task.get('attempts', 0)}
    if irreversible:
        return {**info, 'resurrectable': False, 'reason': '任务标记为不可逆，禁止自动重放'}
    if state == 'COMPLETED':
        return {**info, 'resurrectable': False, 'reason': '已完成，无需恢复'}
    match = _re.search(r'在 (\S+) 执行：(.+)', objective)
    if not match:
        return {**info, 'resurrectable': False, 'reason': 'objective 未包含节点与命令'}
    node, command = match.group(1), match.group(2).strip()
    if not apply:
        return {**info, 'resurrectable': True, 'node': node, 'command': command,
                'note': 'dry-run，确认后加 --apply 执行'}
    result = nodes.exec_command(node, command, timeout=120)
    history = task.get('history') or []
    if isinstance(history, str):
        try:
            history = json.loads(history)
        except ValueError:
            history = []
    history.append({'from': state, 'to': 'RUNNING' if result['status'] == 'completed' else 'FAILED',
                    'at': now(), 'note': 'phoenix resurrect'})
    task['history'] = history
    task['output'] = (result.get('output') or '')[:2000]
    task['state'] = 'COMPLETED' if result['status'] == 'completed' else 'FAILED'
    task['updated_at'] = now()
    flow.save(doc)
    return {**info, 'resurrectable': True, 'node': node, 'command': command,
            'status': result['status'], 'exit': result.get('exit_code'),
            'new_state': task['state'], 'output': task['output'][:200]}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('monitor')
    sub.add_parser('snapshots')
    sub.add_parser('faults')
    dr = sub.add_parser('disaster')
    dr.add_argument('--tag', required=True)
    cf = sub.add_parser('classify')
    cf.add_argument('--text', required=True)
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
    sl = sub.add_parser('seal')
    sl.add_argument('--tag', required=True)
    us = sub.add_parser('unseal')
    us.add_argument('--tag', required=True)
    us.add_argument('--to', required=True)
    res = sub.add_parser('resurrect')
    res.add_argument('--task', required=True)
    res.add_argument('--apply', action='store_true')
    a = parser.parse_args(argv)
    if a.action == 'monitor':
        print(json.dumps(monitor(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'disaster':
        print(json.dumps(disaster(a.tag), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'faults':
        print(json.dumps(faults(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'classify':
        cls = classify_fault(a.text)
        print(json.dumps({'class': cls, 'policy': FAULTS.get(cls)}, ensure_ascii=False, indent=2))
        return 0
    if a.action == 'snapshots':
        print(json.dumps(probe_snapshots(), ensure_ascii=False, indent=2))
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
    if a.action == 'seal':
        print(json.dumps(seal(a.tag), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'unseal':
        print(json.dumps(unseal(a.tag, a.to), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'backups':
        print(json.dumps(backup_list(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'resurrect':
        print(json.dumps(resurrect(a.task, a.apply), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
