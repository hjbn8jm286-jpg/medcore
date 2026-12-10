#!/usr/bin/env python3
"""VELTRIX Build Matrix —— 跨系统构建矩阵。

根据 fabric 能力注册表，判断某类项目能在哪些节点「原生」构建/测试，
明确区分原生 / 交叉编译 / 模拟运行（后两者当前未验证，不谎称可用）。

CLI：
  buildmatrix.py plan --type swift|python|c|node|go [--action build|test]
  buildmatrix.py run --type python --command "python3 -V"
"""
import argparse
import json
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import fabric
import nodes

TOOL_FOR = {
    'swift': ['swift', 'xcodebuild'],
    'c': ['gcc', 'clang'],
    'python': ['python3'],
    'node': ['node'],
    'go': ['go'],
    'rust': ['rustc'],
}


def plan(project_type, mode='build'):
    registry = fabric.show()
    needed = TOOL_FOR.get(project_type, [])
    native, blocked = [], []
    for node in registry.get('nodes', []):
        tools = set(node.get('toolchain') or [])
        online = bool(node.get('online'))
        if not online:
            blocked.append({'node': node['node'], 'reason': '离线'})
        elif any(tool in tools for tool in needed):
            native.append({'node': node['node'], 'arch': node.get('arch'), 'os': node.get('os')})
        else:
            blocked.append({'node': node['node'],
                            'reason': '缺少工具链：' + ','.join(needed) if needed else '类型未知'})
    return {'project_type': project_type, 'mode': mode,
            'native': native, 'blocked': blocked,
            'cross_compile': '未验证（当前无交叉工具链）',
            'simulation': '未验证（未配置模拟运行环境）',
            'note': '只把「原生」列为可执行；交叉编译与模拟运行不谎称可用'}


def run(project_type, command, timeout=120):
    matrix = plan(project_type)
    results = []
    for item in matrix['native']:
        node = item['node']
        try:
            result = nodes.exec_command(node, command, timeout=timeout)
            results.append({'node': node, 'status': result['status'],
                            'exit': result.get('exit_code'),
                            'output': (result.get('output') or '')[-400:]})
        except (OSError, ValueError) as exc:
            results.append({'node': node, 'status': 'error', 'error': str(exc)})
    return {'project_type': project_type, 'command': command,
            'results': results,
            'passed': sum(1 for r in results if r['status'] == 'completed'),
            'failed': sum(1 for r in results if r['status'] != 'completed')}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    plan_p = sub.add_parser('plan')
    plan_p.add_argument('--type', required=True, choices=list(TOOL_FOR))
    plan_p.add_argument('--mode', default='build', choices=('build', 'test'))
    run_p = sub.add_parser('run')
    run_p.add_argument('--type', required=True, choices=list(TOOL_FOR))
    run_p.add_argument('--command', required=True)
    run_p.add_argument('--timeout', type=int, default=120)
    a = parser.parse_args(argv)
    if a.action == 'plan':
        print(json.dumps(plan(a.type, a.mode), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'run':
        print(json.dumps(run(a.type, a.command, a.timeout), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
