#!/usr/bin/env python3
"""VELTRIX Apps —— 七系统应用发现与注册表（真实扫描，不伪造）。

CLI：
  apps.py scan --node windows|mac|macos-vm|ubuntu|fedora|opensuse|arch
  apps.py registry            # 扫描全部节点并落盘
  apps.py search --query fire --node windows
  apps.py show
"""
import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import nodes

STORE = Path.home() / 'Veltrix-Workspace' / 'apps' / 'registry.json'
ALL_NODES = ('mac', 'windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch')

WINDOWS_CMD = ('Get-StartApps | ForEach-Object { $_.Name + "|" + $_.AppID }')
LINUX_CMD = ('for f in /usr/share/applications/*.desktop ~/.local/share/applications/*.desktop; do n=$(sed -n "s/^Name=//p" "$f" 2>/dev/null | head -1); [ -n "$n" ] && echo "$n|$f"; done 2>/dev/null | head -80')
MAC_CMD = ('for a in /Applications/*.app; do [ -d "$a" ] && echo "$(basename "$a" .app)|$a"; done | head -120')


def now():
    return datetime.now(timezone.utc).isoformat()


def _parse(text, node):
    rows = []
    seen = set()
    for line in (text or '').splitlines():
        line = line.strip()
        if not line or '|' not in line:
            continue
        name, ident = line.split('|', 1)
        name = name.strip()
        if not name or name.lower() in seen:
            continue
        seen.add(name.lower())
        rows.append({'name': name, 'exec': ident.strip()[:200], 'node': node})
    return rows


def scan(node, timeout=60):
    if node == 'windows':
        command = WINDOWS_CMD
    elif node in ('mac', 'macos-vm'):
        command = MAC_CMD
    else:
        command = LINUX_CMD
    result = nodes.exec_command(node, command, timeout=timeout)
    return {'node': node, 'status': result['status'],
            'apps': _parse(result.get('output') or '', node)}


def registry(nodes_to_scan=None):
    entries = []
    errors = []
    for node in (nodes_to_scan or ALL_NODES):
        try:
            result = scan(node)
            entries.extend(result['apps'])
            if result['status'] != 'completed':
                errors.append({'node': node, 'status': result['status']})
        except (OSError, ValueError, KeyError) as exc:
            errors.append({'node': node, 'error': str(exc)})
    doc = {'updated_at': now(), 'apps': entries, 'errors': errors}
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    STORE.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'count': len(entries), 'nodes': len({a['node'] for a in entries}),
            'errors': errors, 'path': str(STORE)}


def show():
    if not STORE.is_file():
        return {'updated_at': None, 'apps': []}
    return json.loads(STORE.read_text(encoding='utf-8'))


def search(query=None, node=None, limit=50):
    doc = show()
    rows = []
    for app in doc.get('apps', []):
        if node and app['node'] != node:
            continue
        if query and query.lower() not in app['name'].lower():
            continue
        rows.append(app)
        if len(rows) >= limit:
            break
    return {'query': query, 'node': node, 'count': len(rows), 'apps': rows}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    scan_p = sub.add_parser('scan')
    scan_p.add_argument('--node', required=True)
    sub.add_parser('registry')
    sub.add_parser('show')
    search_p = sub.add_parser('search')
    search_p.add_argument('--query')
    search_p.add_argument('--node')
    a = parser.parse_args(argv)
    if a.action == 'scan':
        print(json.dumps(scan(a.node), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'registry':
        print(json.dumps(registry(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'show':
        print(json.dumps(show(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'search':
        print(json.dumps(search(a.query, a.node), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
