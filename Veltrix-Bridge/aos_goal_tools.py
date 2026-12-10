#!/usr/bin/env python3
"""Goal Engine 领域工具包（A/B/C 共用调度，不另建系统）。

G1 infra / G2 medcore / G3 dev —— 由 aos_goal 按 domains 调用。
"""
from __future__ import annotations

import json
import subprocess
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'


def infra_health() -> dict:
    """G1：八节点资源池健康快照 + 关键入口探测。"""
    import aos_goal
    import resources
    pool = aos_goal.pool_snapshot()
    gate = resources.gate()
    pressure = resources.pressure()
    debian = _debian_reachability()
    online = [n['id'] for n in pool['nodes'] if n.get('online')]
    # fabric 可达或任一路探通即视为 infra 健康证据（主机直连失败不挡整体）
    debian_ok = bool(debian.get('ssh_fixed') or debian.get('windows_l2_ok'))
    return {
        'ok': True,
        'online': online,
        'online_count': len(online),
        'pool': pool,
        'gate': {k: gate.get(k) for k in ('allow_new_tasks', 'allow_vm_start', 'allow_full_force', 'parallelism')},
        'pressure': pressure,
        'debian': debian,
        'debian_reachable': debian_ok,
    }


def _debian_reachability() -> dict:
    """主机 debian-fixed 优先；失败则经 Windows L2 探测（不让神灯窗口拖死整域）。"""
    info = {
        'ssh_fixed': False,
        'windows_l2_ok': False,
        'path': None,
        'output': '',
        'error': None,
    }
    try:
        proc = subprocess.run(
            ['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=6', 'debian-fixed',
             'echo DEBIAN_OK; uname -m; hostname'],
            capture_output=True, text=True, timeout=15)
        if proc.returncode == 0 and 'DEBIAN_OK' in (proc.stdout or ''):
            info.update({
                'ssh_fixed': True,
                'path': 'host-debian-fixed',
                'output': (proc.stdout or '')[:300],
                'exit_code': 0,
            })
            return info
        info['error'] = ((proc.stderr or proc.stdout or '')[:200] or 'host_ssh_failed')
        info['exit_code'] = proc.returncode
    except Exception as exc:  # noqa: BLE001
        info['error'] = str(exc)[:200]

    # Fallback: Windows on same bridge100
    try:
        import nodes
        ps = r'''
$ErrorActionPreference='Continue'
$ping=[bool](Test-Connection 10.211.55.80 -Count 1 -Quiet -ErrorAction SilentlyContinue)
$tcp='closed'
try {
  $c=New-Object System.Net.Sockets.TcpClient
  $iar=$c.BeginConnect('10.211.55.80',22,$null,$null)
  $ok=$iar.AsyncWaitHandle.WaitOne(2500,$false)
  if($ok -and $c.Connected){ $tcp='open'; $c.Close() }
} catch {}
$ssh=''
$ec=1
cmd /c "ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=6 debianx64@10.211.55.80 echo WIN_TO_DEBIAN_OK 2>nul"
if($LASTEXITCODE -eq 0){ $ssh='WIN_TO_DEBIAN_OK'; $ec=0 }
Write-Output ("PING="+$ping+";TCP="+$tcp+";SSH_EC="+$ec+";SSH="+$ssh)
'''
        r = nodes.exec_command('windows', ps, timeout=40)
        out = (r.get('output') or '').strip().splitlines()
        line = next((x for x in reversed(out) if 'PING=' in x), '')
        ping = 'PING=True' in line
        tcp_open = 'TCP=open' in line
        ssh_ok = 'SSH_EC=0' in line or 'WIN_TO_DEBIAN_OK' in line
        info['windows_l2'] = {'line': line[:200], 'task_id': r.get('task_id'), 'raw_ec': r.get('exit_code')}
        info['windows_l2_ok'] = bool(ping or tcp_open or ssh_ok)
        if info['windows_l2_ok']:
            info['path'] = 'windows-l2-bridge100'
            info['output'] = line[:300]
            if not info.get('error'):
                info['error'] = 'host_ssh_blocked_used_windows_fallback'
    except Exception as exc:  # noqa: BLE001
        info['windows_l2_error'] = str(exc)[:200]
    return info


def medcore_isolated_probe() -> dict:
    """G2：隔离 QA / hub 对照（不打开日常 app）。"""
    import aos_goal
    qa = Path('/private/tmp/MedCoreQA/MedCore.app')
    daily = Path.home() / 'Applications' / 'MedCore.app'
    host = {
        'qa_bundle_exists': qa.is_dir(),
        'qa_id': None,
        'daily_exists': daily.is_dir(),
        'daily_running_observed': False,
    }
    try:
        if qa.is_dir():
            out = subprocess.run(
                ['/usr/libexec/PlistBuddy', '-c', 'Print CFBundleIdentifier', str(qa / 'Contents/Info.plist')],
                capture_output=True, text=True, timeout=10)
            host['qa_id'] = (out.stdout or '').strip()
    except Exception as exc:  # noqa: BLE001
        host['qa_error'] = str(exc)[:120]
    try:
        ps = subprocess.run(['ps', '-axo', 'args='], capture_output=True, text=True, timeout=10)
        host['daily_running_observed'] = '/Applications/MedCore.app/Contents/MacOS/MedCore' in (ps.stdout or '')
    except Exception:
        pass

    hub = {'ok': False, 'error': 'skipped'}
    try:
        import nodes
        online = {n['id'] for n in nodes.discover() if n.get('online')}
        if 'macos-vm' in online:
            r = nodes.exec_command(
                'macos-vm',
                "/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' /Applications/MedCore.app/Contents/Info.plist; "
                "/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' /Applications/MedCore.app/Contents/Info.plist; "
                "echo NOT_LAUNCHED",
                timeout=60)
            hub = {
                'ok': r.get('status') == 'completed' and r.get('exit_code') == 0,
                'output': (r.get('output') or '')[:400],
                'task_id': r.get('task_id'),
            }
        else:
            hub = {'ok': False, 'error': 'macos-vm_offline', 'note': '记录障碍，不阻塞其他域'}
    except Exception as exc:  # noqa: BLE001
        hub = {'ok': False, 'error': str(exc)[:200]}

    ok = bool(host.get('qa_bundle_exists')) or bool(hub.get('ok'))
    return {'ok': ok, 'host': host, 'macos_vm_hub': hub, 'daily_opened_by_engine': False}


def dev_selfcheck() -> dict:
    """G3：研发自检 —— 编译 Goal Engine 关键模块（只读验证）。"""
    bridge = Path(__file__).resolve().parent
    files = ['aos_goal.py', 'aos_goal_tools.py', 'aos_remote.py', 'aos_telegram.py', 'cognitive.py']
    results = []
    ok_all = True
    for name in files:
        path = bridge / name
        if not path.is_file():
            results.append({'file': name, 'ok': False, 'error': 'missing'})
            ok_all = False
            continue
        proc = subprocess.run(['python3', '-m', 'py_compile', str(path)], capture_output=True, text=True, timeout=60)
        row = {'file': name, 'ok': proc.returncode == 0, 'error': (proc.stderr or '')[:200] if proc.returncode else None}
        results.append(row)
        ok_all = ok_all and row['ok']
    return {'ok': ok_all, 'checks': results}


def run_domain_pack(domains: list[str]) -> dict:
    out = {}
    if 'infra' in domains or 'general' in domains:
        try:
            out['infra'] = infra_health()
        except Exception as exc:  # noqa: BLE001
            out['infra'] = {'ok': False, 'error': str(exc)[:200], 'blocked': True}
    if 'medcore' in domains:
        try:
            out['medcore'] = medcore_isolated_probe()
        except Exception as exc:  # noqa: BLE001
            out['medcore'] = {'ok': False, 'error': str(exc)[:200], 'blocked': True}
    if 'dev' in domains:
        try:
            out['dev'] = dev_selfcheck()
        except Exception as exc:  # noqa: BLE001
            out['dev'] = {'ok': False, 'error': str(exc)[:200], 'blocked': True}
    # 跨域：任一域 ok 且无硬失败 → 部分成功可接受；全失败才 fail
    parts = [v for v in out.values() if isinstance(v, dict)]
    ok = any(p.get('ok') for p in parts) and not all(p.get('blocked') for p in parts)
    return {'ok': ok, 'domains': out}
