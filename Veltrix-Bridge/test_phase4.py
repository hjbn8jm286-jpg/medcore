#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 4 —— Shield 审批流 + 网络 + Forge 代理 + 资源直传 验收。"""
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
FLOW = BASE / 'flow.py'
NODES = BASE / 'nodes.py'
RES = BASE / 'resources.py'
POL = BASE / 'policy.py'
FORGE = BASE / 'forge.py'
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


# 1 审批闭环：创建高风险任务 → gate → WAITING_APPROVAL → approve → READY
tid = (j(run([sys.executable, str(FLOW), 'add', '--objective', '开放公网端口 8080'])) or {}).get('id', '')[:8]
run([sys.executable, str(FLOW), 'gate', '--id', tid])
d1 = j(run([sys.executable, str(FLOW), 'approve', '--id', tid, '--note', '验收']))
case('1 approve 闭环', (d1 or {}).get('state') == 'READY', str((d1 or {}).get('state')))

# 2 reject 闭环
tid2 = (j(run([sys.executable, str(FLOW), 'add', '--objective', '开放公网端口 8080 2'])) or {}).get('id', '')[:8]
run([sys.executable, str(FLOW), 'gate', '--id', tid2])
d2 = j(run([sys.executable, str(FLOW), 'reject', '--id', tid2, '--note', '验收拒绝']))
case('2 reject 闭环', (d2 or {}).get('state') == 'CANCELLED', str((d2 or {}).get('state')))

# 3 网络 peer 状态
d3 = j(run([sys.executable, str(NODES), 'discover']))
net = next((n for n in (d3 or []) if n['id'] == 'network'), None)
case('3 网络 peer 状态', net is not None and len(net.get('peers', [])) >= 7,
     'peers=' + str(len((net or {}).get('peers', []))) + ' shared=' + str((net or {}).get('shared_folder', {}).get('exists')))

# 4 资源并行度
d4 = j(run([sys.executable, str(RES), 'gate']))
case('4 资源并行度', (d4 or {}).get('parallelism') in (1, 2, 3), 'p=' + str((d4 or {}).get('parallelism')))

# 5 Forge 默认 Claude 代理（真实多轮）
d5 = {}
for _attempt in range(2):
    r = run([sys.executable, str(FORGE), 'run', '--objective', '读取 flow.py 中 gate 函数并给出一句话结论',
             '--max-turns', '8'], timeout=600)
    d5 = j(r) or {}
    if d5.get('status') == 'completed' and d5.get('final'):
        break
tools = [t for t in d5.get('turns', []) if t.get('kind') == 'tool']
case('5 Forge Claude 多轮收敛', d5.get('status') == 'completed' and bool(d5.get('final')),
     'turns=' + str(len(d5.get('turns', []))) + ' tools=' + str(len(tools)))

# 6 Phase 1-3 回归
d6a = j(run([sys.executable, str(POL), 'check', '--text', '开放公网端口 8080'])) or {}
d6b = j(run([sys.executable, str(POL), 'tool', '--ai', 'claude', '--tool', 'Bash'])) or {}
case('6 Phase1-3 回归', d6a.get('tier') == 'high' and d6b.get('allowed') is False,
     'shield=' + str(d6a.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 4 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(24) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
