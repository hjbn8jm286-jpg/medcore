#!/usr/bin/env python3
"""VELTRIX Infra —— 七系统服务注册表、访问控制、Autopilot（复用 Phoenix）。

  infra.py services          # 七系统服务注册表（真实探测）
  infra.py health            # 复用 phoenix.monitor
  infra.py access            # 访问控制策略
  infra.py autopilot         # 只读健康 + 索引增量 + 完整性校验
"""
import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import nodes
import phoenix

STORE = Path.home() / 'Veltrix-Workspace' / 'infra' / 'registry.json'
ACCESS = Path.home() / 'Veltrix-Workspace' / 'configs' / 'access.json'

SERVICES = ('ssh', 'exec', 'python3', 'vnc', 'http')


def now():
    return datetime.now(timezone.utc).isoformat()


def load_access():
    if ACCESS.is_file():
        try:
            return json.loads(ACCESS.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'default': 'deny', 'allow': []}


def save_access(cfg):
    ACCESS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    ACCESS.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding='utf-8')


def services():
    """探测各节点真实提供的服务（ssh/python3/vnc 端口）。"""
    result = {}
    for node in ('mac', 'windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch'):
        rows = {}
        ssh = nodes.exec_command(node, 'echo INFRA_SSH_OK', timeout=15)
        rows['ssh'] = ssh.get('status') == 'completed' and 'INFRA_SSH_OK' in (ssh.get('output') or '')
        if node in ('mac', 'macos-vm'):
            probe = 'command -v python3 >/dev/null 2>&1 && echo OK || echo MISSING'
        elif node == 'windows':
            probe = 'python --version 2>&1'
        else:
            probe = 'export PATH="$HOME/.local/bin:$PATH"; command -v python3 >/dev/null 2>&1 && echo OK || echo MISSING'
        py = nodes.exec_command(node, probe, timeout=20)
        rows['python3'] = py.get('status') == 'completed' and 'MISSING' not in (py.get('output') or '')
        result[node] = rows
    doc = {'sampled_at': now(), 'services': result}
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    STORE.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    return doc


def health():
    return phoenix.monitor()


def access():
    cfg = load_access()
    return {'default': cfg.get('default', 'deny'), 'allow': cfg.get('allow', []),
            'note': '默认拒绝；仅 allow 列出的节点可被跨系统访问'}


def allow(node, enabled=True):
    cfg = load_access()
    nodes_list = set(cfg.get('allow', []))
    if enabled:
        nodes_list.add(node)
    else:
        nodes_list.discard(node)
    cfg['allow'] = sorted(nodes_list)
    save_access(cfg)
    return {'node': node, 'allowed': enabled, 'allow': cfg['allow']}


def autopilot():
    """只读健康 + 服务注册刷新 + 备份完整性校验（不启动 VM、不改配置）。"""
    health_state = health()
    reg = services()
    verify = phoenix.verify('daily')
    try:
        import cloud
        cloud_state = cloud.probe('api123')
    except (ImportError, OSError, ValueError) as exc:
        cloud_state = {'status': 'unavailable', 'error': str(exc)[:120]}
    try:
        import policy
        ai_state = {ai: policy.tool_allowed(ai, 'desktop_launch')['allowed']
                    for ai in ('codex', 'deepseek', 'claude')}
    except (ImportError, OSError, ValueError):
        ai_state = {}
    return {'health': health_state, 'services': {k: v for k, v in reg['services'].items()},
            'backup_ok': verify.get('ok'), 'backup_files': verify.get('files'),
            'cloud': cloud_state, 'ai_gate': ai_state,
            'note': '只读巡检；Phoenix 备份校验 + Cloud 通道探测 + AI 权限闸门；未启动 VM、未改网络'}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    for name in ('services', 'health', 'access', 'autopilot'):
        sub.add_parser(name)
    al = sub.add_parser('allow')
    al.add_argument('--node', required=True)
    den = sub.add_parser('deny')
    den.add_argument('--node', required=True)
    a = parser.parse_args(argv)
    if a.action == 'services':
        print(json.dumps(services(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'health':
        print(json.dumps(health(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'access':
        print(json.dumps(access(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'autopilot':
        print(json.dumps(autopilot(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'allow':
        print(json.dumps(allow(a.node, True), ensure_ascii=False))
        return 0
    if a.action == 'deny':
        print(json.dumps(allow(a.node, False), ensure_ascii=False))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
