#!/usr/bin/env python3
"""VELTRIX 里程碑门禁 —— 自动检查 Alpha/Beta/RC/Stable 的进入条件。

CLI：
  milestones.py check --gate alpha|beta|rc|stable [--run-tests]
  milestones.py list
"""
import argparse
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent

GATES = {
    'alpha': {
        'desc': '长期目标 + 目标→任务树 + 统一入口',
        'files': ['goals.py', 'veltrix.py', 'test_phase12.py'],
        'tests': ['test_phase12.py'],
    },
    'beta': {
        'desc': '里程碑联动/并行 + SwiftUI Goals + 弹性节点池',
        'files': ['goals.py', 'veltrix.py', 'pool.py',
                  'SwiftUI/Phase12Views.swift', 'test_phase12.py'],
        'tests': ['test_phase12.py'],
    },
    'rc': {
        'desc': 'Cloud/Network 接口 + 资源稳定 + 门禁',
        'files': ['cloud.py', 'pool.py', 'resources.py', 'maintenance.py',
                  'test_phase8.py', 'test_phase9.py'],
        'tests': ['test_phase8.py', 'test_phase9.py'],
    },
    'stable': {
        'desc': '全量回归通过',
        'files': ['test_all.py'],
        'tests': ['test_all.py'],
    },
}


def check(gate, run_tests=False):
    spec = GATES.get(gate)
    if spec is None:
        raise ValueError('未知里程碑：' + gate)
    missing = [name for name in spec['files'] if not (BASE / name).exists()]
    result = {'gate': gate, 'desc': spec['desc'], 'files_ok': not missing,
              'missing': missing, 'tests': spec['tests'], 'tests_ok': None}
    if run_tests and not missing:
        failures = []
        for script in spec['tests']:
            path = BASE / script
            if not path.is_file():
                failures.append(script + ':missing')
                continue
            proc = subprocess.run([sys.executable, str(path)], capture_output=True, text=True, timeout=2400)
            if proc.returncode != 0:
                failures.append(script + ':failed')
        result['tests_ok'] = not failures
        result['test_failures'] = failures
    result['passed'] = result['files_ok'] and (result['tests_ok'] is not False)
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    check_p = sub.add_parser('check')
    check_p.add_argument('--gate', required=True, choices=list(GATES))
    check_p.add_argument('--run-tests', action='store_true')
    sub.add_parser('list')
    a = parser.parse_args(argv)
    if a.action == 'list':
        print(json.dumps({name: spec['desc'] for name, spec in GATES.items()},
                         ensure_ascii=False, indent=2))
        return 0
    result = check(a.gate, a.run_tests)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0 if result['passed'] else 1


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
