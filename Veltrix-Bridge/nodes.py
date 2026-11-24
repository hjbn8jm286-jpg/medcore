#!/usr/bin/env python3
"""VELTRIX Node Capability Protocol — 七系统统一能力协议。

复用 Veltrix Bridge / Codex Network Center 的授权层（hub 任务队列 + loopback 审批），
不直接 SSH/PowerShell 绕过授权。每项能力按节点家族声明，并经实际探测标注可用性：
  discover / exec / files / launch / build / test / monitor / logs / recover

用法：
  nodes.py discover
  nodes.py exec --node fedora --command 'uname -sm'
  nodes.py monitor --node fedora
"""
import argparse
import json
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

HUB_ROOT = 'http://127.0.0.1:17941/api/hub/'
WORKSPACE = Path.home() / 'Veltrix-Workspace'

# 家族 → 能力声明（静态声明；实际是否可用由探测决定，不冒充）
FAMILY_CAPS = {
    'darwin': ['exec', 'files', 'launch', 'build', 'test', 'monitor', 'logs', 'recover'],
    'linux': ['exec', 'files', 'build', 'test', 'monitor', 'logs', 'recover'],
    'windows': ['exec', 'powershell', 'files', 'launch', 'build', 'test', 'monitor', 'logs', 'recover'],
}
FAMILY = {
    'mac': 'darwin', 'macos-vm': 'darwin', 'windows': 'windows',
    'ubuntu': 'linux', 'fedora': 'linux', 'opensuse': 'linux', 'arch': 'linux',
}
TERMINAL = {'completed', 'failed', 'cancelled', 'timed_out', 'interrupted'}


class Hub:
    """hub API 客户端；审批仅 loopback（hub 自身强制），本机即被授权的主控。"""

    def __init__(self, timeout=30):
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        self.timeout = timeout

    def call(self, path, data=None):
        raw = json.dumps(data).encode() if data is not None else None
        request = urllib.request.Request(
            HUB_ROOT + path, data=raw, headers={'X-Network-Center': 'hub'})
        with self.opener.open(request, timeout=self.timeout) as response:
            return json.load(response)


def discover(client=None):
    """系统发现：在线状态 + 家族 + 声明能力。"""
    client = client or Hub()
    status = client.call('status')
    nodes = []
    windows_online = bool(status.get('windows_worker', {}).get('online'))
    nodes.append({'id': 'windows', 'family': 'windows', 'online': windows_online,
                  'capabilities': FAMILY_CAPS['windows']})
    for node in status.get('linux_nodes', []):
        family = FAMILY.get(node['id'], 'linux')
        nodes.append({'id': node['id'], 'family': family, 'online': bool(node.get('online')),
                      'platform': node.get('platform'),
                      'capabilities': FAMILY_CAPS.get(family, ['exec'])})
    nodes.append({'id': 'mac', 'family': 'darwin', 'online': True,
                  'capabilities': FAMILY_CAPS['darwin']})
    order = ['mac', 'windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch']
    nodes = sorted(nodes, key=lambda n: order.index(n['id']) if n['id'] in order else len(order))
    shared = Path(str(status.get('shared_mac', '')))
    shared_probe = {'path': str(shared), 'exists': shared.is_dir(),
                    'readable': False, 'writable': False}
    if shared.is_dir():
        probe = shared / '.veltrix-probe'
        try:
            probe.write_text('veltrix', encoding='utf-8')
            shared_probe['writable'] = True
            shared_probe['readable'] = probe.read_text(encoding='utf-8') == 'veltrix'
            probe.unlink()
        except OSError:
            pass
    peers = [{'peer': n['id'], 'online': n['online'],
              'transport': ('local' if n['id'] == 'mac' else
                            ('hub-worker' if n['id'] == 'windows' else 'ssh'))}
             for n in nodes]
    nodes.append({'id': 'network', 'family': 'network',
                  'online': all(p['online'] for p in peers),
                  'capabilities': ['peer-status'],
                  'shared_folder': shared_probe,
                  'peers': peers})
    return nodes


def adapt_command(node, command):
    """统一 shell 适配：Windows 用 PowerShell 语法，Unix 原样返回。"""
    if node != 'windows':
        return command
    adapted = command
    adapted = adapted.replace(' && ', '; ').replace('||', ';')
    adapted = adapted.replace('python3 ', 'python ')
    adapted = adapted.replace('shasum -a 256', 'Get-FileHash -Algorithm SHA256')
    return adapted


def target_online(client, node):
    """提交前检查目标在线；离线立即失败，不无限排队。"""
    if node == 'mac':
        return True
    status = client.call('status')
    if node == 'windows':
        return bool(status.get('windows_worker', {}).get('online'))
    for entry in status.get('linux_nodes', []):
        if entry.get('id') == node:
            return bool(entry.get('online'))
    return False


def submit(client, node, text, timeout=60, kind='command'):
    if not target_online(client, node):
        return {'id': '', 'status': 'offline', 'exit_code': None, 'output': '',
                'error': '目标节点离线，未提交（不排队等待）'}
    task = client.call('tasks', {'kind': kind, 'target': node, 'text': text,
                                 'timeout': timeout, 'files': []})
    client.call('approve', {'id': task['id']})
    deadline = time.monotonic() + timeout + 120
    while True:
        current = client.call('task?id=' + task['id'])
        if current['status'] in TERMINAL:
            return current
        if time.monotonic() > deadline:
            client.call('cancel', {'id': task['id']})
            return {**current, 'status': 'timed_out', 'error': '等待超时，已请求取消'}
        time.sleep(0.5)


def exec_command(node, command, timeout=60, client=None, touch=True):
    """远程执行：经 hub 队列 + 审批，不直连。"""
    client = client or Hub()
    if node == 'mac':
        command_text = command
    else:
        command_text = command
    result = submit(client, node, command_text, timeout=timeout)
    if result['status'] == 'completed' and touch:
        _touch_activity(node)   # 供 standby 判断空闲（探活应传 touch=False）
    return {'node': node, 'status': result['status'], 'exit_code': result.get('exit_code'),
            'output': (result.get('output') or '')[-4000:], 'error': result.get('error'),
            'task_id': result['id']}


def _touch_activity(node):
    """轻量标记：记录节点最近被使用的时间（供 standby 空闲释放判断）。"""
    try:
        d = Path.home() / '.veltrix-activity'
        d.mkdir(parents=True, exist_ok=True, mode=0o700)
        import time as _t
        (d / node).write_text(str(int(_t.time())), encoding='utf-8')
    except OSError:
        pass


def monitor(node, client=None):
    """资源监测：按家族下发只读指标命令。"""
    if node == 'mac':
        command = ('printf "os=%s\\n" "$(sw_vers -productVersion)"; '
                   'sysctl -n hw.logicalcpu hw.memsize; vm_stat | head -5')
    elif FAMILY.get(node) == 'windows':
        command = ("$o=Get-CimInstance Win32_OperatingSystem;"
                   "$c=Get-CimInstance Win32_ComputerSystem;"
                   "@{cpus=$c.NumberOfLogicalProcessors;mem_total_kib=$o.TotalVisibleMemorySize;"
                   "mem_free_kib=$o.FreePhysicalMemory}|ConvertTo-Json -Compress")
    else:
        command = ('printf "os=%s\\n" "$(uname -srm)"; '
                   'nproc; awk \'/MemTotal|MemAvailable/ {print}\' /proc/meminfo; df -Pk / | tail -1')
    return exec_command(node, command, timeout=30, client=client)


def collect_logs(task_id, client=None):
    """日志采集：读取 hub 任务输出与回执。"""
    client = client or Hub()
    task = client.call('task?id=' + task_id)
    return {'task_id': task_id, 'status': task['status'], 'exit_code': task.get('exit_code'),
            'output': task.get('output'), 'error': task.get('error')}


def launch(node, target, client=None):
    """应用启动：按家族下发启动命令。target 为可执行名/路径，仅启动不等待。"""
    client = client or Hub()
    if FAMILY.get(node) == 'windows':
        command = 'Start-Process "' + target + '"'
    elif FAMILY.get(node) == 'darwin':
        command = 'open -a "' + target + '"'
    else:
        command = 'setsid "' + target + '" >/dev/null 2>&1 < /dev/null & printf LAUNCHED'
    return exec_command(node, command, timeout=30, client=client)


def build(node, command, client=None):
    """构建：下发构建命令（调用者提供确切命令，本层不猜语言/工具链）。"""
    return exec_command(node, command, timeout=300, client=client)


def test(node, command, client=None):
    """测试：下发测试命令。"""
    return exec_command(node, command, timeout=300, client=client)


def recover(node, client=None):
    """失败恢复：重查在线状态并跑只读探针，返回是否恢复。"""
    client = client or Hub()
    if not target_online(client, node):
        return {'node': node, 'recovered': False, 'reason': 'node offline'}
    probe_text = ('Write-Output VELTRIX_RECOVER_OK' if FAMILY.get(node) == 'windows'
                  else 'printf VELTRIX_RECOVER_OK')
    probe = exec_command(node, probe_text, timeout=30, client=client)
    return {'node': node, 'recovered': probe['status'] == 'completed',
            'probe': probe['status'], 'output': (probe['output'] or '')[:200]}


def files_send(node, path, client=None):
    """文件传输：上传到 hub 后作为任务输入（不直连 SFTP）。"""
    client = client or Hub()
    source = Path(path)
    if not source.is_file() or source.is_symlink():
        raise ValueError('需要普通文件')
    data = source.read_bytes()
    if len(data) > 64 * 1024 * 1024:
        raise ValueError('单文件上限 64 MB')
    request = urllib.request.Request(
        HUB_ROOT + 'upload?name=' + urllib.parse.quote(source.name),
        data=data, headers={'X-Network-Center': 'hub'})
    with client.opener.open(request, timeout=client.timeout) as response:
        return json.load(response)


def verify_capabilities(client=None):
    """实际探测：对每个在线节点跑一次只读 exec + monitor，标注真实可用性。"""
    client = client or Hub()
    nodes = discover(client)
    report = []
    for node in nodes:
        entry = {'node': node['id'], 'online': node['online'],
                 'declared': node['capabilities'], 'verified': []}
        if node['online'] and target_online(client, node['id']):
            probe_text = ('Write-Output VELTRIX_PROBE_OK' if node['family'] == 'windows'
                          else 'printf VELTRIX_PROBE_OK')
            probe = exec_command(node['id'], probe_text, timeout=30, client=client)
            entry['exec'] = probe['status']
            entry['verified'] = ['exec'] if probe['status'] == 'completed' and 'VELTRIX_PROBE_OK' in (probe['output'] or '') else []
            if 'monitor' in node['capabilities']:
                metric = monitor(node['id'], client=client)
                entry['monitor'] = metric['status']
                if metric['status'] == 'completed':
                    entry['verified'].append('monitor')
        report.append(entry)
    return report


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('discover')
    sub.add_parser('verify')
    run = sub.add_parser('exec')
    run.add_argument('--node', required=True)
    run.add_argument('--command', required=True)
    run.add_argument('--timeout', type=int, default=60)
    mon = sub.add_parser('monitor')
    mon.add_argument('--node', required=True)
    send = sub.add_parser('files')
    send.add_argument('--node', required=True)
    send.add_argument('--file', required=True, type=Path)
    logs = sub.add_parser('logs')
    logs.add_argument('--task-id', required=True)
    launch_p = sub.add_parser('launch')
    launch_p.add_argument('--node', required=True)
    launch_p.add_argument('--target', required=True)
    build_p = sub.add_parser('build')
    build_p.add_argument('--node', required=True)
    build_p.add_argument('--command', required=True)
    test_p = sub.add_parser('test')
    test_p.add_argument('--node', required=True)
    test_p.add_argument('--command', required=True)
    rec = sub.add_parser('recover')
    rec.add_argument('--node', required=True)
    a = parser.parse_args(argv)

    if a.action == 'discover':
        print(json.dumps(discover(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'verify':
        print(json.dumps(verify_capabilities(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'exec':
        result = exec_command(a.node, a.command, timeout=a.timeout)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0 if result['status'] == 'completed' else 1
    if a.action == 'monitor':
        print(json.dumps(monitor(a.node), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'files':
        print(json.dumps(files_send(a.node, a.file), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'logs':
        print(json.dumps(collect_logs(a.task_id), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'launch':
        print(json.dumps(launch(a.node, a.target), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'build':
        result = build(a.node, a.command)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0 if result['status'] == 'completed' else 1
    if a.action == 'test':
        result = test(a.node, a.command)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0 if result['status'] == 'completed' else 1
    if a.action == 'recover':
        print(json.dumps(recover(a.node), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, RuntimeError, urllib.error.URLError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
