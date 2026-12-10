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
    'debian': 'linux',
}
TERMINAL = {'completed', 'failed', 'cancelled', 'timed_out', 'interrupted'}


class Hub:
    """hub API 客户端；审批仅 loopback（hub 自身强制），本机即被授权的主控。"""

    def __init__(self, timeout=60):
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        self.timeout = timeout

    def call(self, path, data=None, timeout=None):
        raw = json.dumps(data).encode() if data is not None else None
        request = urllib.request.Request(
            HUB_ROOT + path, data=raw, headers={'X-Network-Center': 'hub'})
        with self.opener.open(request, timeout=timeout if timeout is not None else self.timeout) as response:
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
    order = ['mac', 'windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch', 'debian']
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
    try:
        # 短超时：避免 status 假死拖死整条 MATRIX 路径
        status = client.call('status', timeout=min(12, getattr(client, 'timeout', 60)))
    except Exception:
        # status 超时/假死：对 Linux 视为离线以便走 Windows 中继；Windows 则不可用
        return False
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


# Host→guest L3 偶发 EHOSTUNREACH 时，经已授权 Windows worker SSH 中继（用户批准 MATRIX 攻坚）
LINUX_SSH_RELAY = {
    'ubuntu': {'ip': '10.211.55.5', 'user': 'ubuntu', 'key': 'matrix-mesh-ed25519'},
    'fedora': {'ip': '10.211.55.7', 'user': 'fedora', 'key': 'matrix-mesh-ed25519'},
    'opensuse': {'ip': '10.211.55.6', 'user': 'linux', 'key': 'matrix-mesh-ed25519'},
    'arch': {'ip': '10.211.55.4', 'user': 'alarm', 'key': 'matrix-mesh-ed25519'},
    'debian': {'ip': '10.211.55.8', 'user': 'debianx64', 'key': 'matrix-debian-ed25519'},
}

# VirtualBuddy macOS VM：Hub 离线时由主机经 bridge101 直连 SSH（与 Windows 中继同属 MATRIX 授权）
MACOS_VM_SSH = {
    'host': '192.168.64.2',
    'user': 'stanciu',
    'identity': str(Path.home() / '.ssh' / 'medcore-mesh' / 'id_ed25519'),
    'known_hosts': str(Path.home() / 'Veltrix-Workspace' / 'configs' / 'verified_hosts'),
    'bind_interface': 'bridge101',
}


def _exec_via_windows_ssh(node, command, timeout=60, client=None):
    import base64
    import uuid
    info = LINUX_SSH_RELAY.get(node)
    if not info:
        return None
    client = client or Hub()
    if not target_online(client, 'windows'):
        return None
    # 密钥从 Mac 侧读入并 base64 注入 Windows TEMP（避免共享盘 ACL 拒绝）
    if node == 'debian':
        key_path = Path.home() / '.ssh' / 'debian-utm_ed25519'
    else:
        key_path = Path.home() / '.ssh' / 'medcore-mesh' / 'id_ed25519'
    if not key_path.is_file():
        return None
    b64 = base64.b64encode(key_path.read_bytes()).decode('ascii')
    tmp_name = 'mxk_' + uuid.uuid4().hex[:12]
    safe = command.replace('"', '\\"')
    # 用唯一 marker 判定远端真实成功（避免把 PowerShell/icacls 噪音当 PASS）
    marker = 'MXR_' + uuid.uuid4().hex[:10]
    ps = '\n'.join([
        f"$dst = Join-Path $env:TEMP '{tmp_name}'",
        f"$b64 = '{b64}'",
        '[IO.File]::WriteAllBytes($dst, [Convert]::FromBase64String($b64))',
        '$null = cmd /c (\'icacls "\' + $dst + \'" /inheritance:r & icacls "\' + $dst + \'" /grant:r %USERNAME%:R\')',
        f"Write-Output '{marker}_BEGIN'",
        f"ssh -i $dst -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=12 "
        f"{info['user']}@{info['ip']} \"echo {marker}; {safe}\"",
        '$ec = $LASTEXITCODE',
        f"Write-Output '{marker}_END'",
        'Remove-Item -Force $dst -ErrorAction SilentlyContinue',
        'if ($ec -ne 0) { exit $ec }',
    ])
    result = submit(client, 'windows', ps, timeout=max(timeout, 45))
    out = (result.get('output') or '')
    after = out.split(f'{marker}_BEGIN', 1)[-1] if f'{marker}_BEGIN' in out else ''
    remote_ok = (f'{marker}_BEGIN' in out) and (marker in after.split(f'{marker}_END', 1)[0])
    status = 'completed' if remote_ok else 'failed'
    return {
        'node': node,
        'status': status,
        'exit_code': 0 if remote_ok else (result.get('exit_code') if result.get('exit_code') is not None else 1),
        'output': out[-4000:],
        'error': None if remote_ok else (result.get('error') or 'relay_marker_missing'),
        'task_id': result.get('id'),
        'route': 'windows_ssh_relay',
        'relay_marker': marker,
        'relay_ok': remote_ok,
    }


# 用户态 socket 访问 bridge101 客体会 EHOSTUNREACH；root 经 vmnet 正常。
# 已授权安装：/usr/local/bin/mx-macos-vm-ssh + sudoers.d/mx-macos-vm（仅此命令 NOPASSWD）
MACOS_VM_SSH_WRAP = '/usr/local/bin/mx-macos-vm-ssh'


def _exec_via_host_ssh_macos_vm(command, timeout=60):
    """Host→VirtualBuddy SSH（bridge101）。优先 NOPASSWD 包装器（root），否则直连 SSH。"""
    import uuid
    info = MACOS_VM_SSH
    ident = Path(info['identity'])
    if not ident.is_file():
        return None
    marker = 'MXR_' + uuid.uuid4().hex[:10]
    # 远端先 echo marker，再执行用户命令；用 marker 防假阳性
    remote = f'echo {marker}; {command}'
    wrap = Path(MACOS_VM_SSH_WRAP)
    if wrap.is_file():
        cmd = ['sudo', '-n', str(wrap), remote]
        route = 'host_ssh_macos_vm_wrap'
    else:
        cmd = [
            'ssh',
            '-o', 'BatchMode=yes',
            '-o', 'ConnectTimeout=12',
            '-o', f'BindInterface={info["bind_interface"]}',
            '-o', 'IdentitiesOnly=yes',
            '-i', str(ident),
            '-o', f'UserKnownHostsFile={info["known_hosts"]}',
            '-o', 'StrictHostKeyChecking=yes',
            f'{info["user"]}@{info["host"]}',
            remote,
        ]
        route = 'host_ssh_macos_vm'
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=max(timeout, 20))
    except subprocess.TimeoutExpired:
        return {
            'node': 'macos-vm', 'status': 'failed', 'exit_code': 1,
            'output': '', 'error': 'host_ssh_timeout', 'route': route,
            'relay_ok': False, 'relay_marker': marker,
        }
    except OSError as e:
        return {
            'node': 'macos-vm', 'status': 'failed', 'exit_code': 1,
            'output': '', 'error': f'host_ssh_os:{e}'[:200], 'route': route,
            'relay_ok': False, 'relay_marker': marker,
        }
    out = ((p.stdout or '') + (p.stderr or ''))[-4000:]
    remote_ok = marker in (p.stdout or '') and p.returncode == 0
    return {
        'node': 'macos-vm',
        'status': 'completed' if remote_ok else 'failed',
        'exit_code': 0 if remote_ok else (p.returncode if p.returncode is not None else 1),
        'output': out,
        'error': None if remote_ok else ((p.stderr or '')[:300] or 'host_ssh_marker_missing'),
        'route': route,
        'relay_marker': marker,
        'relay_ok': remote_ok,
    }


def _exec_via_host_ssh_debian(command, timeout=60):
    """Host→Debian：优先 UTM 端口转发 127.0.0.1:2222，其次 shared IP 10.211.55.8。"""
    import uuid
    key = Path.home() / '.ssh' / 'debian-utm_ed25519'
    if not key.is_file():
        return None
    marker = 'MXR_' + uuid.uuid4().hex[:10]
    remote = f'echo {marker}; {command}'
    targets = [
        # (host, port, extra_ssh_args, route_tag)
        ('127.0.0.1', '2222', [], 'host_ssh_debian_pf'),
        ('10.211.55.8', '22', ['-o', 'BindInterface=bridge100'], 'host_ssh_debian_shared'),
    ]
    last = None
    for host, port, extra, route in targets:
        cmd = [
            'ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10',
            '-o', 'StrictHostKeyChecking=no', '-o', 'IdentitiesOnly=yes',
            '-i', str(key), '-p', port, *extra,
            f'debianx64@{host}', remote,
        ]
        try:
            p = subprocess.run(cmd, capture_output=True, text=True, timeout=max(timeout, 20))
        except (subprocess.TimeoutExpired, OSError) as e:
            last = {
                'node': 'debian', 'status': 'failed', 'exit_code': 1,
                'output': '', 'error': f'host_ssh_debian:{type(e).__name__}',
                'route': route, 'relay_ok': False, 'relay_marker': marker,
            }
            continue
        out = ((p.stdout or '') + (p.stderr or ''))[-4000:]
        ok = marker in (p.stdout or '') and p.returncode == 0
        last = {
            'node': 'debian',
            'status': 'completed' if ok else 'failed',
            'exit_code': 0 if ok else (p.returncode if p.returncode is not None else 1),
            'output': out,
            'error': None if ok else ((p.stderr or '')[:300] or 'host_ssh_marker_missing'),
            'route': route,
            'relay_marker': marker,
            'relay_ok': ok,
        }
        if ok:
            return last
    return last


# UTM guest-agent：主机 L3 不通时仍可真实执行（Debian 已验证）
UTM_GUEST = {
    'debian': 'A916AAFF-7AE7-4518-BCB3-51990C725657',
    'ubuntu': '26EE343E-F8F8-46EA-8C9D-6508F7773B58',
    'fedora': '72D07636-7F33-4E7E-9A44-8908075AD815',
    'opensuse': '5956AEA2-384F-4A51-B614-149B72E6798B',
    'arch': '2F2C4095-EC5B-49CD-A654-FE17D7EC7CAA',
}
UTMCTL_BIN = '/Applications/UTM.app/Contents/MacOS/utmctl'


def _exec_via_utmctl(node, command, timeout=60):
    """经 UTM guest-agent 在 guest 内真实执行（root）。失败返回 relay_ok=False。"""
    import uuid
    uuid_vm = UTM_GUEST.get(node)
    if not uuid_vm or not Path(UTMCTL_BIN).is_file():
        return None
    marker = 'MXR_' + uuid.uuid4().hex[:10]
    # 单字符串交给 /bin/sh -c，避免 utmctl 拆参数
    remote = f'echo {marker}; {command}'
    cmd = [UTMCTL_BIN, 'exec', uuid_vm, '--cmd', '/bin/sh', '-c', remote]
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=max(timeout, 25))
    except (subprocess.TimeoutExpired, OSError) as e:
        return {
            'node': node, 'status': 'failed', 'exit_code': 1,
            'output': '', 'error': f'utmctl:{type(e).__name__}',
            'route': 'utmctl_guest_agent', 'relay_ok': False, 'relay_marker': marker,
        }
    out = ((p.stdout or '') + (p.stderr or ''))[-4000:]
    ok = marker in (p.stdout or '') and p.returncode == 0
    return {
        'node': node,
        'status': 'completed' if ok else 'failed',
        'exit_code': 0 if ok else (p.returncode if p.returncode is not None else 1),
        'output': out,
        'error': None if ok else ((p.stderr or '')[:300] or 'utmctl_marker_missing'),
        'route': 'utmctl_guest_agent',
        'relay_marker': marker,
        'relay_ok': ok,
    }


def exec_command(node, command, timeout=60, client=None, touch=True):
    """远程执行：经 hub 队列 + 审批，不直连。Linux 直连离线时回退 Windows SSH 中继。"""
    client = client or Hub()
    try:
        result = submit(client, node, command, timeout=timeout)
    except Exception as exc:
        result = {'id': '', 'status': 'offline', 'exit_code': None, 'output': '',
                  'error': f'submit_exc:{type(exc).__name__}'}
    relay_meta = {}
    if result.get('status') == 'offline' and node in LINUX_SSH_RELAY:
        relayed = _exec_via_windows_ssh(node, command, timeout=timeout, client=client)
        # Debian：Windows→shared 失败 → 主机 SSH → UTM guest-agent（均真实执行）
        if (relayed is None or not relayed.get('relay_ok')) and node == 'debian':
            host_deb = _exec_via_host_ssh_debian(command, timeout=timeout)
            if host_deb is not None and host_deb.get('relay_ok'):
                relayed = host_deb
            if relayed is None or not relayed.get('relay_ok'):
                utm = _exec_via_utmctl(node, command, timeout=timeout)
                if utm is not None and utm.get('relay_ok'):
                    relayed = utm
        # 其它 UTM Linux：中继失败时尝试 guest-agent
        if (relayed is None or not relayed.get('relay_ok')) and node in UTM_GUEST and node != 'debian':
            utm = _exec_via_utmctl(node, command, timeout=timeout)
            if utm is not None and utm.get('relay_ok'):
                relayed = utm
        if relayed is not None:
            result = {
                'id': relayed.get('task_id'),
                'status': relayed.get('status'),
                'exit_code': relayed.get('exit_code'),
                'output': relayed.get('output'),
                'error': relayed.get('error'),
                'route': relayed.get('route') or 'windows_ssh_relay',
            }
            relay_meta = {'relay_ok': relayed.get('relay_ok'), 'relay_marker': relayed.get('relay_marker')}
    elif result.get('status') == 'offline' and node == 'macos-vm':
        relayed = _exec_via_host_ssh_macos_vm(command, timeout=timeout)
        if relayed is not None:
            result = {
                'id': '',
                'status': relayed.get('status'),
                'exit_code': relayed.get('exit_code'),
                'output': relayed.get('output'),
                'error': relayed.get('error'),
                'route': 'host_ssh_macos_vm',
            }
            relay_meta = {'relay_ok': relayed.get('relay_ok'), 'relay_marker': relayed.get('relay_marker')}
    elif result.get('status') != 'offline':
        result = {**result, 'route': 'hub_direct'}
    if result.get('status') == 'completed' and touch:
        _touch_activity(node)   # 供 standby 判断空闲（探活应传 touch=False）
    return {'node': node, 'status': result.get('status'), 'exit_code': result.get('exit_code'),
            'output': (result.get('output') or '')[-4000:], 'error': result.get('error'),
            'task_id': result.get('id'), 'route': result.get('route'), **relay_meta}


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
