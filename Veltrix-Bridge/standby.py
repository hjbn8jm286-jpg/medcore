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
    'always': ['mac', 'fedora'],
    'ondemand': ['ubuntu', 'opensuse', 'arch', 'windows', 'macos-vm'],
    'cold': [],
    'idle_minutes': 15,
    'note': '常驻层永不自动暂停；按需层空闲超时自动暂停；冷备层完全关机',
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
        if not os.path.isfile(PARALLELS):
            return {'ok': False, 'error': 'prlctl 不存在'}
        proc = subprocess.run([PARALLELS, 'stop', 'Windows 11'], capture_output=True, text=True, timeout=180)
        return {'ok': proc.returncode == 0, 'error': (proc.stderr or '')[:120], 'mode': 'shutdown'}
    if node == 'macos-vm':
        return {'ok': False, 'error': 'VirtualBuddy 无 CLI，需手动关闭', 'mode': 'manual'}
    name = UTM_NAMES.get(node)
    if not name:
        return {'ok': False, 'error': '不支持释放：' + node}
    proc = subprocess.run(['osascript', '-e', 'tell application "UTM" to stop virtual machine "%s"' % name],
                          capture_output=True, text=True, timeout=180)
    return {'ok': proc.returncode == 0, 'error': (proc.stderr or '')[:120], 'mode': 'shutdown'}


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
    limit = profile.get('idle_minutes', 15)
    actions = []
    for node in profile['ondemand']:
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
            actions.append({'node': node, 'action': 'suspend(dry-run)', 'idle_minutes': round(idle_min, 1)})
            continue
        result = _suspend(node)
        actions.append({'node': node, 'action': 'suspend', 'ok': result.get('ok'),
                        'idle_minutes': round(idle_min, 1), 'error': result.get('error', '')})
    return {'apply': apply, 'idle_limit_minutes': limit, 'actions': actions}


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
