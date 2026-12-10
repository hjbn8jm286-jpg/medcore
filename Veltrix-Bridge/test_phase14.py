#!/usr/bin/env python3
"""VELTRIX 5.1 Seven-System Fusion —— 阶段 1-5 验收（不伪造）。"""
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


import fabric
import buildmatrix
import workspace
import portal
import pool

# 1 七系统能力注册表
reg = fabric.show()
case('1 能力注册表', len(reg.get('nodes', [])) == 7 and all(n.get('online') for n in reg['nodes']),
     'nodes=' + str(len(reg.get('nodes', []))))

# 2 构建矩阵（swift 只 mac 系）
swift = buildmatrix.plan('swift')
python = buildmatrix.plan('python')
case('2 构建矩阵', [n['node'] for n in swift['native']] == ['mac', 'macos-vm']
     and len(python['native']) >= 5, 'swift=' + str(len(swift['native'])) + ' py=' + str(len(python['native'])))

# 3 构建矩阵真实跨节点执行
r = buildmatrix.run('python', 'python3 -V', timeout=60)
case('3 跨节点真实执行', r['passed'] >= 4, 'passed=' + str(r['passed']) + '/' + str(len(r['results'])))

# 4 工作区 创建+同步+校验
ws = workspace.create('phase14-' + str(len(workspace.list_projects()['projects'])), str(BASE))
synced = workspace.sync(ws['id'], 'ubuntu')
verified = workspace.verify(ws['id'], 'ubuntu')
case('4 分布式工作区', synced['status'] == 'completed' and verified['ok'],
     'files=' + str(ws['files']) + ' matched=' + str(verified['matched']))

# 5 应用门户 生命周期
portal.register('p14-sleep', 'ubuntu', 'sleep 60')
launched = portal.launch('p14-sleep')
import time
time.sleep(2)
state = portal.status('p14-sleep')
stopped = portal.stop('p14-sleep')
case('5 应用门户', launched.get('status') == 'launched' and state.get('running') and stopped.get('stopped'),
     'pid=' + str(launched.get('pid')))

# 6 弹性池 闸门
ens = pool.ensure('test')
start_dry = pool.start('fedora')
stop_guard = pool.stop('fedora', apply=True, approved=False)
case('6 弹性池闸门', start_dry.get('dry_run') is True and stop_guard.get('ok') is False,
     'picked=' + str(ens.get('picked')) + ' guard=' + str(stop_guard.get('reason'))[:30])

# 7 回归
d = j(run([sys.executable, str(BASE / 'policy.py'), 'check', '--text', '开放公网端口 8080'])) or {}
case('7 回归', d.get('tier') == 'high', 'tier=' + str(d.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX 5.1 验收（阶段1-5）：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(20) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
