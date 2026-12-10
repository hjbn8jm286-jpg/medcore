#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 8 —— 配额管理 + 动态并发 + 资源释放 验收（不调用 Claude）。"""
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
import tri_scheduler

# 1 按日用量
d = resources.usage_by_day(7)
case('1 按日用量', isinstance(d.get('by_day'), dict), 'since=' + str(d.get('since')))

# 2 释放建议
r = resources.release()
case('2 释放建议', isinstance(r.get('suggestions'), list) and r['count'] >= 1,
     'count=' + str(r.get('count')))

# 3 快照含新字段
snap = resources.snapshot()
case('3 快照含新字段', 'usage_by_day' in snap and 'release' in snap, 'ok')

# 4 调度器动态并发（按资源压力封顶）
gate = resources.gate()
cap = gate['parallelism']
capped = all(tri_scheduler.Scheduler(n).parallelism <= max(1, min(n, cap, 3))
             for n in (1, 2, 3, 5, 10))
case('4 调度器动态并发', capped, 'cap=' + str(cap) + ' Scheduler(10)=' + str(tri_scheduler.Scheduler(10).parallelism))

# 5 CLI usage-days
d = j(run([sys.executable, str(BASE / 'resources.py'), 'usage-days', '--days', '7'])) or {}
case('5 CLI usage-days', 'by_day' in d, 'ok')

# 6 CLI release
d = j(run([sys.executable, str(BASE / 'resources.py'), 'release'])) or {}
case('6 CLI release', 'suggestions' in d, 'ok')

# 7 Phase 1-7 回归（关键点）
d = j(run([sys.executable, str(BASE / 'policy.py'), 'check', '--text', '开放公网端口 8080'])) or {}
case('7 Phase1-7 回归', d.get('tier') == 'high', 'shield=' + str(d.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 8 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(20) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
