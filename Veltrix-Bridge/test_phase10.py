#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 10 —— 一键目标执行 验收（不调用 Claude）。"""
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


import cognitive
import memory

# 1 低风险 auto → 直接执行
d = cognitive.auto('巡检各节点磁盘和内存', timeout=120)
case('1 低风险自动执行', d.get('status') == 'accepted' and d.get('risk') == 'low',
     'status=' + str(d.get('status')) + ' steps=' + str([s['key'] for s in d.get('steps', [])]))

# 2 高风险 auto → 待审批
d2 = cognitive.auto('开放公网端口 8080')
case('2 高风险转审批', d2.get('status') == 'awaiting_approval' and d2.get('risk') == 'high',
     'approvals=' + str(d2.get('approvals')))

# 3 执行结果写入 Memory
hits = memory.search('auto：', project='veltrix')
case('3 Memory 记录', len(hits) >= 1, 'count=' + str(len(hits)))

# 4 计划落盘
plans = list((Path.home() / 'Veltrix-Workspace' / 'reports' / 'cognitive').glob('*.json'))
case('4 计划落盘', len(plans) >= 1, 'plans=' + str(len(plans)))

# 5 CLI auto
d = j(run([sys.executable, str(BASE / 'cognitive.py'), 'auto', '巡检各节点磁盘和内存',
           '--timeout', '120'])) or {}
case('5 CLI auto', d.get('status') in ('accepted', 'awaiting_approval'), 'status=' + str(d.get('status')))

# 6 结构化汇报字段
case('6 结构化汇报', all(k in d2 for k in ('plan', 'status', 'risk', 'note')), 'ok')

# 7 Phase 1-9 回归
d = j(run([sys.executable, str(BASE / 'policy.py'), 'check', '--text', '开放公网端口 8080'])) or {}
case('7 Phase1-9 回归', d.get('tier') == 'high', 'shield=' + str(d.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 10 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(20) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
