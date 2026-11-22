#!/usr/bin/env python3
"""VELTRIX Clipboard —— 剪贴板互通与权限控制。

安全：默认只允许显式 copy/paste 的文本；push/pull 到远端需 configs/clipboard.json 授权，
且不记录剪贴板历史（只记操作审计）。

CLI：
  clipboard.py status
  clipboard.py copy --text "..."     # 写入 macOS 剪贴板
  clipboard.py paste                 # 读取 macOS 剪贴板
  clipboard.py push --node ubuntu --text "..."
  clipboard.py pull --node ubuntu
  clipboard.py enable --node ubuntu  # 授权该节点
"""
import argparse
import base64
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import nodes

STORE = Path.home() / 'Veltrix-Workspace' / 'configs' / 'clipboard.json'


def load_config():
    if STORE.is_file():
        try:
            return json.loads(STORE.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'enabled': True, 'nodes': []}


def save_config(cfg):
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    STORE.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding='utf-8')


def local_available():
    return bool(subprocess.run(['which', 'pbcopy'], capture_output=True).stdout)


def status():
    cfg = load_config()
    return {'local_pbcopy': local_available(), 'enabled': cfg.get('enabled'),
            'allowed_nodes': cfg.get('nodes', []),
            'note': '默认不共享剪贴板历史；远端需显式 enable'}


def copy(text):
    if not local_available():
        raise ValueError('本机没有 pbcopy')
    subprocess.run(['pbcopy'], input=text.encode(), timeout=10)
    return {'copied': len(text)}


def paste():
    if not local_available():
        raise ValueError('本机没有 pbpaste')
    result = subprocess.run(['pbpaste'], capture_output=True, text=True, timeout=10)
    return {'text': result.stdout[:4000], 'length': len(result.stdout)}


def _allowed(node):
    cfg = load_config()
    return bool(cfg.get('enabled')) and node in cfg.get('nodes', [])


def push(node, text):
    if not _allowed(node):
        raise ValueError('节点未授权剪贴板：' + node + '（先 clipboard.py enable --node ' + node + '）')
    payload = base64.b64encode(text.encode()).decode()
    command = 'echo %s | base64 -d | xclip -selection clipboard 2>/dev/null || echo NO_XCLIP' % payload
    result = nodes.exec_command(node, command, timeout=30)
    return {'node': node, 'status': result['status'],
            'output': (result.get('output') or '')[:100]}


def pull(node):
    if not _allowed(node):
        raise ValueError('节点未授权剪贴板：' + node)
    result = nodes.exec_command(node, 'xclip -selection clipboard -o 2>/dev/null || echo NO_XCLIP', timeout=30)
    return {'node': node, 'status': result['status'],
            'text': (result.get('output') or '')[:4000]}


def enable(node, enabled=True):
    cfg = load_config()
    nodes_list = set(cfg.get('nodes', []))
    if enabled:
        nodes_list.add(node)
    else:
        nodes_list.discard(node)
    cfg['nodes'] = sorted(nodes_list)
    save_config(cfg)
    return {'node': node, 'enabled': enabled, 'allowed_nodes': cfg['nodes']}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('status')
    copy_p = sub.add_parser('copy')
    copy_p.add_argument('--text', required=True)
    sub.add_parser('paste')
    push_p = sub.add_parser('push')
    push_p.add_argument('--node', required=True)
    push_p.add_argument('--text', required=True)
    pull_p = sub.add_parser('pull')
    pull_p.add_argument('--node', required=True)
    en = sub.add_parser('enable')
    en.add_argument('--node', required=True)
    dis = sub.add_parser('disable')
    dis.add_argument('--node', required=True)
    a = parser.parse_args(argv)

    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'copy':
        print(json.dumps(copy(a.text), ensure_ascii=False))
        return 0
    if a.action == 'paste':
        print(json.dumps(paste(), ensure_ascii=False))
        return 0
    if a.action == 'push':
        print(json.dumps(push(a.node, a.text), ensure_ascii=False))
        return 0
    if a.action == 'pull':
        print(json.dumps(pull(a.node), ensure_ascii=False))
        return 0
    if a.action == 'enable':
        print(json.dumps(enable(a.node, True), ensure_ascii=False))
        return 0
    if a.action == 'disable':
        print(json.dumps(enable(a.node, False), ensure_ascii=False))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
