#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 7 —— 资源与配额监控 验收（不调用 Claude）。"""
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
results = []


def run(args, timeout=120):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)


def j(r):
    try:
        return json.loads(r.stdout)
    except ValueError:
        return None


def case(name, ok, detail=''):
    results.append((name, bool(ok), detail[:70]))


import resources

# 1 综合压力（含 swap）
p = resources.pressure()
case('1 综合压力', p.get('free_percent') is not None and p.get('swap_percent') is not None,
     'free=' + str(p.get('free_percent')) + '% swap=' + str(p.get('swap_percent')) + '% level=' + p['level'])

# 2 分级逻辑（单元：swap 主导）
resources.memory_free = lambda: 40
resources.swap = lambda: {'used_percent': 80}
case('2 swap 高→critical', resources.gate()['parallelism'] == 1 and resources.gate()['allow_new_tasks'] is False,
     'swap=80%')
resources.memory_free = lambda: 40
resources.swap = lambda: {'used_percent': 60}
case('3 swap 中→warn', resources.pressure()['level'] == 'warn', 'swap=60%')
resources.memory_free = lambda: 40
resources.swap = lambda: {'used_percent': 10}
case('4 健康→ok', resources.pressure()['level'] == 'ok', 'swap=10%')

# 5 快照结构（恢复真实实现）
import importlib
importlib.reload(resources)
snap = resources.snapshot()
case('5 快照结构', all(k in snap for k in ('memory', 'swap', 'disk', 'vms', 'ai_usage')),
     'keys=' + ','.join(sorted(snap.keys())))

# 6 AI 用量统计
usage = resources.ai_usage()
case('6 AI 用量统计', isinstance(usage.get('by_provider'), dict) and usage['sample'] > 0,
     'providers=' + str(len(usage.get('by_provider', {}))) + ' sample=' + str(usage.get('sample')))

# 7 CLI snapshot
d = j(run([sys.executable, str(BASE / 'resources.py'), 'snapshot'])) or {}
case('7 CLI snapshot', 'memory' in d and 'ai_usage' in d, 'ok')

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 7 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(20) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
