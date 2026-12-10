#!/usr/bin/env python3
"""VELTRIX Standby —— 按需在线：常驻 / 按需 / 冷备三层 + 空闲释放 + 白名单自愈。

  standby.py status              # 每台节点的层、最近使用、在线状态
  standby.py touch --node ubuntu # 手动标记「刚用过」
  standby.py idle --apply        # 暂停空闲超时的按需 VM（默认 dry-run）
  standby.py heal --apply        # 拉起离线的常驻 VM（默认 dry-run）
  standby.py config              # 查看/修改策略

原则：只暂停「按需层」且「空闲超时」的 VM；常驻层永不自动暂停。
"""
import argparse
import json
import os
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import nodes

STORE = Path.home() / 'Veltrix-Workspace' / 'standby'
CONFIG = STORE / 'profile.json'
ACTIVITY = Path.home() / '.veltrix-activity'

DEFAULT_PROFILE = {
    'always': ['mac'],                       # 宿主永久常驻
    'protected': ['windows'],                # 任务保护层：有租约时不关机
    'ondemand': ['fedora', 'ubuntu', 'opensuse', 'arch'],
    'cold': ['macos-vm'],                    # 冷备：不自动管理
    'idle_minutes': 15,
    'note': 'always=永久常驻；protected=需租约才动；ondemand=空闲按压力释放；cold=完全手动',
}

UTM_NAMES = {'ubuntu': 'Ubuntu Desktop 26.04.1 LTS',
             'fedora': 'Fedora KDE 45',
             'opensuse': 'openSUSE Tumbleweed',
             'arch': 'ArchLinux'}
UTM_DOCS = Path.home() / 'Library/Containers/com.utmapp.UTM/Data/Documents'
PARALLELS = '/Applications/Parallels Desktop.app/Contents/MacOS/prlctl'


def now():
    return datetime.now(timezone.utc).isoformat()


def load_profile():
    if CONFIG.is_file():
        try:
            return {**DEFAULT_PROFILE, **json.loads(CONFIG.read_text(encoding='utf-8'))}
        except (OSError, ValueError):
            pass
    return dict(DEFAULT_PROFILE)


def save_profile(profile):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    CONFIG.write_text(json.dumps(profile, ensure_ascii=False, indent=2), encoding='utf-8')


def touch(node):
    """标记节点「刚被使用过」。由 nodes.exec_command 调用。"""
    try:
        ACTIVITY.mkdir(parents=True, exist_ok=True, mode=0o700)
        (ACTIVITY / node).write_text(str(int(time.time())), encoding='utf-8')
    except OSError:
        pass


def last_used(node):
    path = ACTIVITY / node
    if not path.is_file():
        return None
    try:
        return int(path.read_text(encoding='utf-8').strip())
    except (OSError, ValueError):
        return None


def online(node):
    try:
        result = nodes.exec_command(node, 'echo STANDBY_OK', timeout=12, touch=False)
        return result.get('status') == 'completed' and 'STANDBY_OK' in (result.get('output') or '')
    except (OSError, ValueError):
        return False


def _suspend(node):
    """释放一台 VM 的内存。

    实测：UTM 的 suspend 只「暂停」不释放内存（QEMU 进程仍在，RSS 不降），
    所以这里用「关机」—— 代价是下次冷启动约 90 秒，收益是真释放 4GB。
    """
    if node == 'windows':
        # Parallels Standard 不支持 prlctl stop/start，但客体内部可以优雅关机：
        # 经 SSH 执行 shutdown /s /t 60（留 60 秒宽限，可用 shutdown /a 取消）
        try:
            result = nodes.exec_command('windows', 'shutdown /s /t 60 /c "VELTRIX idle release"', timeout=30)
            ok = result.get('status') == 'completed'
            return {'ok': ok, 'mode': 'guest-shutdown',
                    'note': '经 SSH 触发客体关机，60 秒宽限', 'error': '' if ok else (result.get('error') or '')[:120]}
        except (OSError, ValueError) as exc:
            return {'ok': False, 'error': str(exc)[:120], 'mode': 'guest-shutdown'}
    if node == 'macos-vm':
        return {'ok': False, 'error': 'VirtualBuddy 无 CLI，需手动关闭', 'mode': 'manual'}
    name = UTM_NAMES.get(node)
    if not name:
        return {'ok': False, 'error': '不支持释放：' + node}
    proc = subprocess.run(['osascript', '-e', 'tell application "UTM" to stop virtual machine "%s"' % name],
                          capture_output=True, text=True, timeout=180)
    return {'ok': proc.returncode == 0, 'error': (proc.stderr or '')[:120], 'mode': 'shutdown'}


# 用可执行文件名精确匹配（避免 pip 误中 pipewire 这类）
BUSY_EXECUTABLES = ('cc1', 'cc1plus', 'gcc', 'cc', 'clang', 'clang-18', 'ld', 'as',
                    'swiftc', 'swift-frontend', 'swift-build',
                    'make', 'ninja', 'cargo', 'rustc', 'javac', 'dotnet', 'msbuild',
                    'npm', 'yarn', 'pnpm', 'pip', 'pip3', 'apt', 'apt-get', 'dnf',
                    'pacman', 'zypper', 'rsync', 'scp', 'tar', 'git', 'curl', 'wget',
                    'pytest', 'python3', 'node', 'qemu-img')


def busy(node, threshold=1):
    """关机前检查：节点上是否有长时间任务在跑（编译/测试/下载/传输）。"""
    pattern = '|'.join(BUSY_EXECUTABLES)
    # 兼容 Linux/Windows：优先用可执行名精确匹配
    script = ("(ps -Ao comm= 2>/dev/null || ps -Ao args=) | grep -xE '%s' | wc -l" % pattern)
    try:
        result = nodes.exec_command(node, script, timeout=15, touch=False)
        count = int((result.get('output') or '0').strip() or 0)
    except (OSError, ValueError):
        return {'busy': None, 'count': None, 'note': '无法检测'}
    return {'busy': count >= threshold, 'count': count,
            'note': ('有 %d 个疑似长任务在跑' % count) if count else '空闲'}


def _qemu_running(node):
    """虚拟机进程是否还活着（哪怕是暂停态——暂停仍占内存）。"""
    name = UTM_NAMES.get(node)
    if not name:
        return False
    try:
        out = subprocess.run(['ps', '-Ao', 'command'], capture_output=True, text=True, timeout=15).stdout
        return ('-name ' + name) in out
    except (OSError, subprocess.SubprocessError):
        return False


def _disk_cpu():
    """磁盘剩余 + CPU 负载（用于综合调度判断）。"""
    disk = None
    try:
        out = subprocess.run(['df', '-k', '/'], capture_output=True, text=True, timeout=10).stdout
        line = out.strip().splitlines()[-1].split()
        if len(line) >= 4:
            total, avail = int(line[1]), int(line[3])
            disk = {'total_gb': round(total / 1048576, 1), 'free_gb': round(avail / 1048576, 1),
                    'free_percent': round(avail / total * 100, 1) if total else None}
    except (OSError, ValueError, subprocess.SubprocessError):
        disk = None
    load = None
    try:
        raw = subprocess.run(['sysctl', '-n', 'vm.loadavg'], capture_output=True, text=True, timeout=10).stdout
        parts = raw.replace('{', '').replace('}', '').split()
        if parts:
            load = {'1m': float(parts[0]), '5m': float(parts[1]) if len(parts) > 1 else None,
                    '15m': float(parts[2]) if len(parts) > 2 else None}
    except (OSError, ValueError, subprocess.SubprocessError):
        load = None
    return {'disk': disk, 'load': load}


def director():
    """Resource Director 总览：资源 + 每节点层/租约/忙碌/空闲 + 调度历史。"""
    try:
        import resources
        pressure = resources.pressure()
    except (ImportError, OSError, ValueError):
        pressure = {}
    rc = _disk_cpu()
    profile = load_profile()
    rows = []
    for node in profile['always'] + profile.get('protected', []) + profile['ondemand'] + profile['cold']:
        layer = ('always' if node in profile['always']
                 else 'protected' if node in profile.get('protected', [])
                 else 'cold' if node in profile['cold'] else 'ondemand')
        try:
            import lease
            state = lease.check(node)
        except (ImportError, OSError, ValueError):
            state = {'leased': False, 'protected': False}
        used = last_used(node)
        rows.append({'node': node, 'layer': layer, 'online': online(node),
                     'leased': state.get('leased'), 'protected': state.get('protected'),
                     'lease_owner': state.get('owner'),
                     'lease_remaining': state.get('remaining_seconds'),
                     'idle_minutes': round((time.time() - used) / 60, 1) if used else None})
    history = []
    # 合并 standby 自身历史 + 租约历史（两者都在 Veltrix-Workspace 下）
    for path in (STORE / 'history.jsonl', Path.home() / 'Veltrix-Workspace' / 'leases' / 'history.jsonl'):
        if not path.is_file():
            continue
        try:
            lines = path.read_text(encoding='utf-8').strip().splitlines()[-10:]
            history.extend(json.loads(line) for line in lines if line.strip())
        except (OSError, ValueError):
            pass
    history = sorted(history, key=lambda x: x.get('at') or '')[-10:]
    return {'pressure': pressure, 'disk': rc.get('disk'), 'load': rc.get('load'),
            'profile': profile, 'nodes': rows, 'history': history,
            'online': sum(1 for r in rows if r['online']), 'total': len(rows)}


def status():
    profile = load_profile()
    rows = []
    for node in profile['always'] + profile['ondemand'] + profile['cold']:
        layer = ('always' if node in profile['always']
                 else 'cold' if node in profile['cold'] else 'ondemand')
        used = last_used(node)
        idle_min = round((time.time() - used) / 60, 1) if used else None
        rows.append({'node': node, 'layer': layer, 'online': online(node),
                     'last_used': (datetime.fromtimestamp(used, timezone.utc).isoformat() if used else None),
                     'idle_minutes': idle_min})
    return {'profile': profile, 'nodes': rows,
            'online': sum(1 for r in rows if r['online']), 'total': len(rows)}


def idle(apply=False):
    """暂停空闲超时的按需层 VM。"""
    profile = load_profile()
    actions = []
    # 压力驱动：critical 时更激进，ok 时更保守
    try:
        import resources
        pressure = resources.pressure()
        level = pressure.get('level', 'warn')
    except (ImportError, OSError, ValueError):
        pressure, level = {}, 'warn'
    limit = {'critical': 3, 'warn': profile.get('idle_minutes', 15), 'ok': 60}.get(level, 15)

    for node in profile.get('protected', []):
        try:
            import lease
            state = lease.check(node)
        except (ImportError, OSError, ValueError):
            state = {'protected': False}
        if state.get('protected'):
            actions.append({'node': node, 'action': 'protect',
                            'reason': '租约保护（%s，剩余 %ss）' % (state.get('owner'), state.get('remaining_seconds')),
                            'lease': state})
        else:
            actions.append({'node': node, 'action': 'idle-unknown',
                            'reason': '保护层但无有效租约'})

    for node in profile['ondemand']:
        try:
            import lease
            state = lease.check(node)
        except (ImportError, OSError, ValueError):
            state = {'protected': False}
        if state.get('protected'):
            actions.append({'node': node, 'action': 'protect',
                            'reason': '租约保护（%s）' % state.get('owner')})
            continue
        reachable = online(node)
        alive = _qemu_running(node)
        if not reachable and not alive:
            actions.append({'node': node, 'action': 'off', 'reason': '已关机，不占内存'})
            continue
        used = last_used(node)
        idle_min = (time.time() - used) / 60 if used else None
        if idle_min is None or idle_min < limit:
            actions.append({'node': node, 'action': 'keep', 'idle_minutes': round(idle_min, 1) if idle_min else None,
                            'reason': '未超时'})
            continue
        if not apply:
            b = busy(node)
            actions.append({'node': node, 'action': 'suspend(dry-run)', 'idle_minutes': round(idle_min, 1),
                            'busy': b.get('busy'), 'busy_note': b.get('note')})
            continue
        # 关机前检查：有长任务在跑就不动
        b = busy(node)
        if b.get('busy'):
            actions.append({'node': node, 'action': 'skip', 'idle_minutes': round(idle_min, 1),
                            'reason': '有关键任务在跑：' + str(b.get('note'))})
            continue
        result = _suspend(node)
        actions.append({'node': node, 'action': 'suspend', 'ok': result.get('ok'),
                        'idle_minutes': round(idle_min, 1), 'error': result.get('error', '')})
    return {'apply': apply, 'idle_limit_minutes': limit, 'pressure_level': level,
            'pressure': pressure.get('reason', ''), 'actions': actions}


def heal(apply=False):
    """拉起离线的常驻层 VM（白名单自愈）。"""
    profile = load_profile()
    actions = []
    for node in profile['always']:
        if node == 'mac':
            continue
        if online(node):
            actions.append({'node': node, 'action': 'ok'})
            continue
        if not apply:
            actions.append({'node': node, 'action': 'start(dry-run)'})
            continue
        result = subprocess.run([sys.executable, str(BASE / 'pool.py'), 'start', '--node', node, '--apply'],
                                capture_output=True, text=True, timeout=180)
        actions.append({'node': node, 'action': 'start', 'ok': result.returncode == 0,
                        'detail': (result.stdout or result.stderr or '')[:160]})
    return {'apply': apply, 'always': profile['always'], 'actions': actions}


def set_layer(node, layer):
    profile = load_profile()
    for key in ('always', 'ondemand', 'cold'):
        if node in profile[key]:
            profile[key].remove(node)
    if layer not in ('always', 'ondemand', 'cold'):
        raise ValueError('未知层级：' + layer)
    profile[layer].append(node)
    save_profile(profile)
    return {'node': node, 'layer': layer, 'profile': profile}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('status')
    sub.add_parser('director')
    sub.add_parser('config')
    t = sub.add_parser('touch')
    t.add_argument('--node', required=True)
    i = sub.add_parser('idle')
    i.add_argument('--apply', action='store_true')
    h = sub.add_parser('heal')
    h.add_argument('--apply', action='store_true')
    s = sub.add_parser('set')
    s.add_argument('--node', required=True)
    s.add_argument('--layer', required=True, choices=('always', 'ondemand', 'cold'))
    a = parser.parse_args(argv)
    if a.action == 'director':
        print(json.dumps(director(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'config':
        print(json.dumps(load_profile(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'touch':
        touch(a.node)
        print(json.dumps({'node': a.node, 'touched': now()}, ensure_ascii=False))
        return 0
    if a.action == 'idle':
        print(json.dumps(idle(a.apply), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'heal':
        print(json.dumps(heal(a.apply), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'set':
        print(json.dumps(set_layer(a.node, a.layer), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
