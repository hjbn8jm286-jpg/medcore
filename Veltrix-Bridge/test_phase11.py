#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 11 —— 一键目标入口 + 批量执行 验收（不调用 Claude）。"""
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

# 1 批量执行（两个低风险目标）
d = cognitive.batch(['巡检各节点磁盘和内存', '网络连通巡检'], timeout=120)
case('1 批量执行', d.get('count') == 2 and d.get('accepted') == 2,
     'count=' + str(d.get('count')) + ' accepted=' + str(d.get('accepted')))

# 2 批量含高风险 → 转审批
d2 = cognitive.batch(['开放公网端口 8080'], timeout=120)
case('2 批量高风险转审批', d2['results'][0]['status'] == 'awaiting_approval',
     'status=' + d2['results'][0]['status'])

# 3 单目标 auto 仍工作
d3 = cognitive.auto('巡检各节点磁盘和内存', timeout=120)
case('3 单目标 auto', d3.get('status') == 'accepted', 'status=' + str(d3.get('status')))

# 4 CLI batch
d4 = j(run([sys.executable, str(BASE / 'cognitive.py'), 'batch',
            '巡检各节点磁盘和内存', '--timeout', '120'])) or {}
case('4 CLI batch', d4.get('count') == 1, 'count=' + str(d4.get('count')))

# 5 SwiftUI 构建产物存在
app = Path.home() / 'Veltrix-Workspace/projects/Veltrix-Bridge-Build/Veltrix Bridge.app'
case('5 SwiftUI 构建产物', (app / 'Contents/MacOS/VeltrixBridge').is_file(), 'app ok')

# 6 Phase 1-10 回归
d = j(run([sys.executable, str(BASE / 'policy.py'), 'check', '--text', '开放公网端口 8080'])) or {}
case('6 Phase1-10 回归', d.get('tier') == 'high', 'shield=' + str(d.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 11 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(20) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
