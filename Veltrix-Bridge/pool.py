#!/usr/bin/env python3
"""VELTRIX Pool —— 弹性节点池：按意图挑在线节点，并给出「需要启动哪些节点」的建议。

CLI：
  pool.py status
  pool.py pick --intent diagnose
  pool.py scale --intent test
"""
import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import cognitive
import nodes

FAMILY_FOR = {
    'develop': ('darwin', 'linux', 'windows'),
    'fix': ('darwin', 'linux', 'windows'),
    'review': ('darwin', 'linux'),
    'analyze': ('darwin', 'linux'),
    'build': ('linux', 'darwin'),
    'test': ('linux', 'darwin'),
    'diagnose': ('linux', 'darwin', 'windows'),
    'netcheck': ('linux', 'darwin'),
    'logcheck': ('linux', 'darwin'),
    'archive': ('linux', 'darwin'),
}


def status():
    systems = nodes.discover()
    rows = []
    for node in systems:
        if node['id'] == 'network':
            continue
        rows.append({'node': node['id'], 'family': node['family'],
                     'online': bool(node['online']),
                     'capabilities': node['capabilities']})
    online = [r for r in rows if r['online']]
    return {'pool': rows, 'online': len(online), 'total': len(rows)}


def pick(intent='diagnose'):
    factory = cognitive.INTENTS.get(intent)
    preferred = list(factory['systems']) if factory else []
    systems = {n['id']: n for n in nodes.discover() if n['id'] != 'network'}
    allowed = FAMILY_FOR.get(intent, ('linux', 'darwin', 'windows'))
    for name in preferred:
        node = systems.get(name)
        if node and node['online'] and node['family'] in allowed:
            return {'intent': intent, 'node': name, 'reason': '首选在线'}
    for name, node in systems.items():
        if node['online'] and node['family'] in allowed:
            return {'intent': intent, 'node': name, 'reason': '回退到首个在线可用节点'}
    return {'intent': intent, 'node': None, 'reason': '没有在线可用节点'}


def scale(intent='test'):
    factory = cognitive.INTENTS.get(intent)
    preferred = list(factory['systems']) if factory else []
    systems = {n['id']: n for n in nodes.discover() if n['id'] != 'network'}
    missing = [name for name in preferred if name in systems and not systems[name]['online']]
    return {'intent': intent, 'preferred': preferred, 'needs_start': missing,
            'note': '离线节点需在 UTM/Parallels 手动启动（不自动开 VM，避免内存压力）'}


UTM_DOCS = Path.home() / 'Library/Containers/com.utmapp.UTM/Data/Documents'
UTM_NAMES = {
    'ubuntu': 'Ubuntu Desktop 26.04.1 LTS',
    'fedora': 'Fedora KDE 45',
    'opensuse': 'openSUSE Tumbleweed',
    'arch': 'ArchLinux',
}


def _click_button(label):
    lines = [
        'tell application "System Events"',
        '  tell process "UTM"',
        '    set w to window 1',
        '    repeat with t in toolbars of w',
        '      repeat with c in UI elements of t',
        '        try',
        '          if (description of c as text) is "' + label + '" then',
        '            click c',
        '            return "clicked"',
        '          end if',
        '        end try',
        '      end repeat',
        '    end repeat',
        '    return "not_found"',
        '  end tell',
        'end tell',
    ]
    script = "\n".join(lines)
    try:
        result = subprocess.run(['osascript', '-e', script],
                                capture_output=True, text=True, timeout=20)
        return (result.stdout or '').strip()
    except (OSError, subprocess.SubprocessError):
        return 'error'


def ensure(intent='test'):
    """按需：挑节点 + 资源闸门 + 离线启动建议。"""
    import resources
    picked = pick(intent)
    gate = resources.gate()
    allow_start = bool(gate.get('allow_new_tasks') and gate.get('allow_vm_start'))
    result = {'intent': intent, 'picked': picked.get('node'), 'reason': picked.get('reason'),
              'resource_level': gate['state']['level'],
              'allow_start': allow_start,
              'allow_new_tasks': gate.get('allow_new_tasks'),
              'allow_vm_start': gate.get('allow_vm_start'),
              'force_vm_start': gate.get('force_vm_start')}
    if picked.get('node') is None:
        offline = scale(intent).get('needs_start') or []
        result['start_candidates'] = offline
        if not allow_start:
            result['note'] = '门禁禁止新开 VM（allow_vm_start/allow_new_tasks）；候选仅供人工：' + ','.join(offline)
        else:
            result['note'] = '无在线可用节点；可考虑启动：' + ','.join(offline)
    return result


def start(node, apply=False):
    name = UTM_NAMES.get(node)
    if not name:
        raise ValueError('未知可启动节点：' + node)
    utm = UTM_DOCS / (name + '.utm')
    if not utm.is_dir():
        raise ValueError('未找到 UTM 包：' + str(utm))
    if not apply:
        return {'node': node, 'action': 'start', 'dry_run': True, 'utm': str(utm)}
    import resources
    gate = resources.gate()
    # 用户显式 FORCE_VM_START：允许在 critical 下单次启 VM（审计文件存在即旁路）
    if gate.get('force_vm_start'):
        pass
    elif not gate.get('allow_new_tasks'):
        return {'node': node, 'action': 'start', 'ok': False,
                'reason': '内存压力 critical，暂不启动', 'gate': gate}
    elif not gate.get('allow_vm_start'):
        return {'node': node, 'action': 'start', 'ok': False,
                'reason': '资源门禁禁止新开 VM（allow_vm_start=false）',
                'force_vm_start': gate.get('force_vm_start'),
                'gate': {'allow_vm_start': False, 'level': (gate.get('state') or {}).get('level'),
                         'swap_percent': (gate.get('state') or {}).get('swap_percent')}}
    subprocess.run(['open', str(utm)], capture_output=True)
    time.sleep(2)
    # 优先 AppleScript 直接启动（已验证对已停 VM 可靠）；点击法仅作兜底
    applescript = subprocess.run(['osascript', '-e',
                                  'tell application "UTM" to start virtual machine "%s"' % name],
                                 capture_output=True, text=True, timeout=60)
    applescript_ok = applescript.returncode == 0
    if not applescript_ok:
        clicked = _click_button('运行')
        return {'node': node, 'action': 'start', 'method': 'click', 'clicked': clicked,
                'ok': clicked == 'clicked', 'applescript_error': (applescript.stderr or '')[:120]}
    # 等待 VM 真正可达（最多 120 秒）
    for _ in range(12):
        time.sleep(10)
        probe = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=6', node, 'echo POOL_OK'],
                               capture_output=True, text=True, timeout=30)
        if 'POOL_OK' in (probe.stdout or ''):
            return {'node': node, 'action': 'start', 'method': 'applescript',
                    'ok': True, 'reachable': True}
    return {'node': node, 'action': 'start', 'method': 'applescript', 'ok': False,
            'reachable': False, 'reason': '启动命令已发，120 秒内未通过 SSH 验证'}


def stop(node, apply=False, approved=False):
    name = UTM_NAMES.get(node)
    if not name:
        raise ValueError('未知可停止节点：' + node)
    if apply and not approved:
        return {'node': node, 'action': 'stop', 'ok': False,
                'reason': '停止 VM 属变更，需 --approved 明确确认'}
    if not apply:
        return {'node': node, 'action': 'stop', 'dry_run': True,
                'utm': str(UTM_DOCS / (name + '.utm'))}
    subprocess.run(['open', str(UTM_DOCS / (name + '.utm'))], capture_output=True)
    time.sleep(2)
    clicked = _click_button('停止')
    return {'node': node, 'action': 'stop', 'clicked': clicked, 'ok': clicked == 'clicked'}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('status')
    pick_p = sub.add_parser('pick')
    pick_p.add_argument('--intent', default='diagnose')
    scale_p = sub.add_parser('scale')
    scale_p.add_argument('--intent', default='test')
    ens = sub.add_parser('ensure')
    ens.add_argument('--intent', default='test')
    st = sub.add_parser('start')
    st.add_argument('--node', required=True)
    st.add_argument('--apply', action='store_true')
    sp = sub.add_parser('stop')
    sp.add_argument('--node', required=True)
    sp.add_argument('--apply', action='store_true')
    sp.add_argument('--approved', action='store_true')
    a = parser.parse_args(argv)
    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'pick':
        print(json.dumps(pick(a.intent), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'scale':
        print(json.dumps(scale(a.intent), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'ensure':
        print(json.dumps(ensure(a.intent), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'start':
        print(json.dumps(start(a.node, a.apply), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'stop':
        print(json.dumps(stop(a.node, a.apply, a.approved), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
