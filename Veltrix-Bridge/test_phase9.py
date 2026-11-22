#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 9 —— 维护与安全清理 验收（不调用 Claude）。"""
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


import maintenance

# 1 扫描
s = maintenance.scan()
targets = [row['target'] for row in s.get('rows', [])]
case('1 扫描可清理项', 'worktrees' in targets and 'tasks' in targets,
     'worktrees=' + str(s['rows'][0]['count']))

# 2 dry-run 不删除
d = maintenance.clean('worktrees', older_than_days=0, apply=False)
case('2 dry-run 不删除', d.get('applied') is False and d.get('dry_run') is True,
     'would_delete=' + str(d.get('would_delete')))

# 3 未批准 apply 被拒（Shield 高风险）
d = maintenance.clean('worktrees', apply=True, approved=False)
case('3 未批准删除被拒', d.get('ok') is False and 'approved' in (d.get('reason') or ''),
     'tier=' + str(d.get('tier')))

# 4 未知目标报错
try:
    maintenance.clean('nope')
    case('4 未知目标报错', False)
except ValueError as exc:
    case('4 未知目标报错', '未知清理目标' in str(exc), 'ok')

# 5 归档（不删除，移动到 archive）
a = maintenance.archive(older_than_days=365)
case('5 归档接口', 'archived' in a and 'destination' in a, 'archived=' + str(a.get('archived')))

# 6 CLI scan
d = j(run([sys.executable, str(BASE / 'maintenance.py'), 'scan'])) or {}
case('6 CLI scan', 'rows' in d, 'ok')

# 7 Phase 1-8 回归
d = j(run([sys.executable, str(BASE / 'policy.py'), 'check', '--text', '开放公网端口 8080'])) or {}
case('7 Phase1-8 回归', d.get('tier') == 'high', 'shield=' + str(d.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 9 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(20) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
