#!/usr/bin/env python3
"""VELTRIX 5.0 Alpha —— 长期目标 + 目标→任务树 验收。"""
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


import goals
import flow as flow_mod

# 1 目标创建（含里程碑）
g = goals.add('验收目标 ' + str(len(goals.load()['goals'])), 'phase12', ['M1', 'M2'])
case('1 目标创建', len(g.get('milestones', [])) == 2, 'milestones=' + str(len(g.get('milestones', []))))

# 2 持久化 + 读取
saved = goals.find(goals.load(), g['id'])
case('2 持久化读取', saved['id'] == g['id'], 'id=' + g['id'][:8])

# 3 目标 → 任务树
r = run([sys.executable, str(BASE / 'veltrix.py'), 'goal', 'plan', '--id', g['id']])
d = j(r) or {}
case('3 目标到任务树', len(d.get('tasks', [])) >= 2, 'tasks=' + str(len(d.get('tasks', []))))

# 4 任务落入 Flow 且带依赖
doc = flow_mod.load()
ids = [t['task'] for t in d.get('tasks', [])]
found = [t for t in doc['tasks'].values() if t['id'][:8] in ids]
case('4 任务落入 Flow', len(found) >= 2, 'found=' + str(len(found)))

# 5 统一入口 list
d = j(run([sys.executable, str(BASE / 'veltrix.py'), 'goal', 'list'])) or {}
case('5 统一入口 list', len(d.get('goals', [])) >= 1, 'goals=' + str(len(d.get('goals', []))))

# 6 run 委托 cognitive.auto（低风险诊断，快）
d = j(run([sys.executable, str(BASE / 'veltrix.py'), 'run', '巡检各节点磁盘和内存',
           '--timeout', '120'])) or {}
case('6 run 委托 auto', d.get('status') in ('accepted', 'awaiting_approval'),
     'status=' + str(d.get('status')))

# 7 里程碑联动（进度）
d = j(run([sys.executable, str(BASE / 'veltrix.py'), 'goal', 'progress', '--id', g['id']])) or {}
case('7 里程碑联动', 'progress' in d and 'milestones' in d, 'progress=' + str(d.get('progress')) + '%')

# 8 里程碑并行（各里程碑首任务无依赖）
pp = goals.add('并行测试 ' + str(len(goals.load()['goals'])), 'phase12', ['P1', 'P2'])
run([sys.executable, str(BASE / 'veltrix.py'), 'goal', 'plan', '--id', pp['id']])
doc2 = flow_mod.load()
first_deps = []
for item in goals.find(goals.load(), pp['id'])['milestones']:
    tasks = [doc2['tasks'].get(t) for t in item.get('tasks', [])]
    tasks = [t for t in tasks if t]
    if tasks:
        first_deps.append(len(tasks[0]['needs']))
case('8 里程碑并行', first_deps and all(d == 0 for d in first_deps), 'first_deps=' + str(first_deps))

# 9 弹性节点池
import pool
st = pool.status()
pk = pool.pick('diagnose')
sc = pool.scale('test')
case('9 弹性节点池', st['online'] >= 1 and pk.get('node') is not None and isinstance(sc.get('needs_start'), list),
     'online=' + str(st['online']) + ' pick=' + str(pk.get('node')))

# 10 Phase 1-11 回归
d = j(run([sys.executable, str(BASE / 'policy.py'), 'check', '--text', '删除生产数据库'])) or {}
case('10 Phase1-11 回归', d.get('tier') == 'low', 'preapproved tier=' + str(d.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX 5.0 Alpha 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(20) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
