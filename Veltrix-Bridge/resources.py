#!/usr/bin/env python3
"""VELTRIX 资源优化 —— 读取 macOS 内存压力，给出并发建议与任务闸门。

压力分级（按可用内存百分比）：
  ok       >= 30%  → 并发 3（调度器硬上限）
  warn     >= 15%  → 并发 2
  critical <  15%  → 并发 1，且新任务排队（不启动）

CLI：
  resources.py pressure
  resources.py gate
"""
import argparse
import json
import re
import subprocess
import sys


def pressure():
    try:
        out = subprocess.run(['memory_pressure'], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        out = ''
    match = re.search(r'free percentage:\s+(\d+)%', out)
    free = int(match.group(1)) if match else None
    if free is None:
        return {'free_percent': None, 'level': 'unknown', 'parallelism': 2,
                'reason': '无法读取内存压力，保守并发 2'}
    if free >= 30:
        level, parallelism, reason = 'ok', 3, '内存充足，允许满并发'
    elif free >= 15:
        level, parallelism, reason = 'warn', 2, '内存偏紧，降并发到 2'
    else:
        level, parallelism, reason = 'critical', 1, '内存紧张，降并发到 1 并排队新任务'
    return {'free_percent': free, 'level': level, 'parallelism': parallelism, 'reason': reason}


def gate():
    state = pressure()
    return {'allow_new_tasks': state['level'] != 'critical',
            'parallelism': state['parallelism'], 'state': state}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('pressure')
    sub.add_parser('gate')
    a = parser.parse_args(argv)
    if a.action == 'pressure':
        print(json.dumps(pressure(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'gate':
        print(json.dumps(gate(), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
