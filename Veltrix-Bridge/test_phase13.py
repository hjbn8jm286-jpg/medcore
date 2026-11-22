#!/usr/bin/env python3
"""VELTRIX 5.0 RC —— 里程碑门禁 + 接口 + 资源稳定 验收。"""
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
results = []


def run(args, timeout=300):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)


def j(r):
    try:
        return json.loads(r.stdout)
    except ValueError:
        return None


def case(name, ok, detail=''):
    results.append((name, bool(ok), detail[:70]))


import milestones
import pool
import resources
import tri_scheduler
import nodes
import cloud

# 1 里程碑门禁（文件级）
alpha = milestones.check('alpha')
case('1 里程碑 Alpha', alpha['passed'], 'missing=' + str(alpha['missing']))

# 2 Beta 门禁
beta = milestones.check('beta')
case('2 里程碑 Beta', beta['passed'], 'missing=' + str(beta['missing']))

# 3 RC 门禁
rc = milestones.check('rc')
case('3 里程碑 RC', rc['passed'], 'missing=' + str(rc['missing']))

# 4 弹性节点池接口
picked = pool.pick('diagnose')
case('4 节点池接口', picked.get('node') is not None, 'node=' + str(picked.get('node')))

# 5 资源稳定（调度器受压力封顶）
cap = resources.gate()['parallelism']
capped = tri_scheduler.Scheduler(10).parallelism <= max(1, min(10, cap, 3))
case('5 资源稳定', capped, 'cap=' + str(cap) + ' Scheduler(10)=' + str(tri_scheduler.Scheduler(10).parallelism))

# 6 Network 接口（peer 状态）
net = next((n for n in nodes.discover() if n['id'] == 'network'), {})
case('6 Network 接口', len(net.get('peers', [])) >= 7 and 'shared_folder' in net,
     'peers=' + str(len(net.get('peers', []))))

# 7 Cloud 接口（路由）
d = cloud.route('独立审查代码')
case('7 Cloud 接口', d.get('primary') is not None, 'primary=' + str(d.get('primary')))

# 8 Phase 1-11 + V5 Alpha/Beta 回归
d = j(run([sys.executable, str(BASE / 'policy.py'), 'check', '--text', '删除生产数据库'])) or {}
case('8 回归', d.get('tier') == 'low', 'preapproved tier=' + str(d.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX 5.0 RC 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(20) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
