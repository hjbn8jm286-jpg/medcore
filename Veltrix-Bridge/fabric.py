#!/usr/bin/env python3
"""VELTRIX Fabric —— Node Capability Registry：真实探测七节点能力。

CLI：
  fabric.py refresh            # 探测全部节点，写 registry.json
  fabric.py show               # 展示当前 registry
  fabric.py probe --node ubu   # 探测单个节点
"""
import argparse
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import nodes

STORE = Path.home() / 'Veltrix-Workspace' / 'fabric' / 'registry.json'
NODE_IDS = ('mac', 'windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch')

TOOL_PROBE = ('gcc', 'clang', 'swift', 'python3', 'node', 'go', 'rustc',
              'make', 'cmake', 'git', 'docker', 'xcodebuild',
              'winget', 'dotnet', 'msbuild', 'powershell')
LANGUAGE_FOR = {'gcc': 'c/c++', 'clang': 'c/c++', 'swift': 'swift', 'python3': 'python',
                'node': 'javascript', 'go': 'go', 'rustc': 'rust', 'xcodebuild': 'swift',
                'winget': 'windows-package', 'dotnet': '.net', 'msbuild': '.net',
                'powershell': 'powershell'}

PROBE = ('uname -m; (. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME") '
         '|| sw_vers -productVersion 2>/dev/null; '
         'for t in ' + ' '.join(TOOL_PROBE) + '; do command -v "$t" 2>/dev/null; done; '
         'df -h / | tail -1; (free -m 2>/dev/null | head -2) || (vm_stat | head -3)')


def now():
    return datetime.now(timezone.utc).isoformat()


def parse_output(text):
    lines = [line.strip() for line in (text or '').splitlines() if line.strip()]
    arch = next((line for line in lines if line in ('arm64', 'aarch64', 'x86_64', 'amd64')), None)
    os_name = None
    tools = []
    disk = mem = None
    for line in lines:
        if line.startswith('/') and '/' in line[1:] and re.search(r'\d+%', line):
            disk = line
        elif re.match(r'^(Mem|PhysMem):', line):
            mem = line
        elif any(line.endswith('/' + tool) or ('/' + tool) in line for tool in TOOL_PROBE):
            name = line.rsplit('/', 1)[-1]
            if name in TOOL_PROBE:
                tools.append(name)
        elif os_name is None and ('LTS' in line or 'Linux' in line or 'openSUSE' in line
                                  or 'Arch' in line or re.match(r'^\d+\.\d+', line)):
            os_name = line
    languages = sorted({LANGUAGE_FOR.get(tool, tool) for tool in dict.fromkeys(tools)})
    return {'arch': arch, 'os': os_name, 'toolchain': sorted(set(tools)),
            'languages': languages, 'disk': disk, 'memory': mem}


def probe_node(node_id, client=None):
    client = client or nodes.Hub()
    try:
        address = client.call('status')
    except Exception:
        address = None
    if node_id == 'windows':
        command = ('foreach ($t in @("winget","dotnet","msbuild","python","python3","node","git","go",'
                   '"rustc","clang","powershell")) { $c = Get-Command $t -ErrorAction SilentlyContinue; '
                   'if ($c) { Write-Output ($t + " " + $c.Source) } }')
        result = nodes.exec_command('windows', command, timeout=30, client=client)
        output = result.get('output') or ''
        tools = []
        for line in output.splitlines():
            parts = line.split()
            if parts and parts[0] in TOOL_PROBE + ('python',):
                tools.append('python3' if parts[0] == 'python' else parts[0])
        return {'node': node_id, 'family': 'windows',
                'online': bool(tools),
                'raw': output[:500], 'arch': 'arm64', 'os': 'Windows 11 ARM',
                'toolchain': sorted(set(tools)),
                'languages': sorted({LANGUAGE_FOR.get(t, t) for t in tools})}
    result = nodes.exec_command(node_id, PROBE, timeout=30, client=client)
    detail = parse_output(result.get('output') or '')
    return {'node': node_id, 'family': nodes.FAMILY.get(node_id, 'darwin' if node_id == 'mac' else 'linux'),
            'online': result['status'] == 'completed' and bool(detail.get('arch')),
            'raw': (result.get('output') or '')[:500], **detail}


def refresh(node_ids=None):
    entries = []
    for node_id in (node_ids or NODE_IDS):
        try:
            entries.append(probe_node(node_id))
        except (OSError, ValueError, KeyError) as exc:
            entries.append({'node': node_id, 'online': False, 'error': str(exc)})
    doc = {'updated_at': now(), 'nodes': entries}
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    STORE.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    return doc


def show():
    if not STORE.is_file():
        return {'updated_at': None, 'nodes': []}
    try:
        return json.loads(STORE.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return {'updated_at': None, 'nodes': []}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('refresh')
    sub.add_parser('show')
    probe_p = sub.add_parser('probe')
    probe_p.add_argument('--node', required=True)
    a = parser.parse_args(argv)
    if a.action == 'refresh':
        print(json.dumps(refresh(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'show':
        print(json.dumps(show(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'probe':
        print(json.dumps(probe_node(a.node), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
