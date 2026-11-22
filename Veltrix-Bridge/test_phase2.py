#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 2 —— Lab + Search 自动化验收（真实调用）。"""
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
SEARCH = BASE / 'search.py'
LAB = BASE / 'evolution.py'
FLOW = BASE / 'flow.py'
MEM = BASE / 'memory.py'
POL = BASE / 'policy.py'
LAB_ID = '783bb1c3890e46aba303ba7355419315'
results = []


def run(args, timeout=300, stdin=None):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout, input=stdin)


def j(result):
    try:
        return json.loads(result.stdout)
    except ValueError:
        return None


def case(name, ok, detail=''):
    results.append((name, bool(ok), detail[:80]))


# 1 Search 索引
r = run([sys.executable, str(SEARCH), 'index'])
d = j(r) or {}
case('1 Search 建索引', d.get('files', 0) > 0 and d.get('symbols', 0) > 0,
     'files=' + str(d.get('files')) + ' symbols=' + str(d.get('symbols')))

# 2 Search 检索
r = run([sys.executable, str(SEARCH), 'find', '--query', 'def gate', '--limit', '5'])
d = j(r) or {}
case('2 Search 检索', d.get('count', 0) >= 1, 'count=' + str(d.get('count')))

# 3 Search 相关上下文
r = run([sys.executable, str(SEARCH), 'context', '--query', 'classify_error'])
d = j(r) or {}
case('3 Search 相关上下文', len(d.get('symbols', [])) + len(d.get('files', [])) >= 1,
     'sym=' + str(len(d.get('symbols', []))) + ' files=' + str(len(d.get('files', []))))

# 4 Lab 状态可读
r = run([sys.executable, str(LAB), 'status'])
d = j(r) or {}
case('4 Lab 状态可读', len(d.get('labs', [])) >= 1, 'labs=' + str(len(d.get('labs', []))))

# 5 Lab 候选交接 → Flow WAITING_APPROVAL
r = run([sys.executable, str(LAB), 'handoff', '--id', LAB_ID, '--target', 'test'])
d = j(r) or {}
case('5 Lab 候选交接审批', d.get('state') == 'WAITING_APPROVAL',
     str(d.get('gate')) + '/' + str(d.get('state')))

# 6 Lab worktree diff 非空
r = run([sys.executable, str(LAB), 'report', '--id', LAB_ID])
d = j(r) or {}
wt = (d.get('report') or {}).get('worktree_diff_stat', '')
case('6 Lab worktree diff', bool(wt) and '暂无改动' not in wt, wt.replace('\n', ' ')[:50])

# 7 Lab VM 同步测试
r = run([sys.executable, str(LAB), 'vmtest', '--id', LAB_ID, '--node', 'ubuntu'])
d = j(r) or {}
case('7 Lab VM 同步测试', d.get('status') == 'completed', 'node=ubuntu exit=' + str(d.get('exit_code')))

# 8 Flow 任务恢复上下文
r = run([sys.executable, str(FLOW), 'list'])
tasks = (j(r) or {}).get('tasks', [])
tid = tasks[0]['id'] if tasks else ''
r = run([sys.executable, str(FLOW), 'context', '--id', tid]) if tid else None
d = (j(r) or {}) if r else {}
case('8 Flow 恢复上下文', 'symbols' in d and 'files' in d and 'memory' in d, 'task=' + tid)

# 9 Shield 三档不回归
r = run([sys.executable, str(POL), 'check', '--text', '开放公网端口 8080'])
d = j(r) or {}
case('9 Shield 不回归', d.get('tier') == 'high' and not d.get('allowed'), 'tier=' + str(d.get('tier')))

# 10 Memory 不回归
r = run([sys.executable, str(MEM), 'add', '--section', 'progress', '--text', 'Phase2 验收记录',
         '--project', 'phase2-accept', '--source', 'claude'])
eid = (j(r) or {}).get('id', '')
r = run([sys.executable, str(MEM), 'search', '--query', 'Phase2 验收', '--project', 'phase2-accept'])
d = j(r) or {}
case('10 Memory 不回归', d.get('count', 0) >= 1, 'id=' + str(eid))

# 11 Flow 九态不回归
a = (j(run([sys.executable, str(FLOW), 'add', '--objective', 'Phase2 回归任务'])) or {}).get('id', '')[:8]
run([sys.executable, str(FLOW), 'transition', '--id', a, '--to', 'READY'])
run([sys.executable, str(FLOW), 'transition', '--id', a, '--to', 'RUNNING'])
r = run([sys.executable, str(FLOW), 'transition', '--id', a, '--to', 'COMPLETED'])
case('11 Flow 九态不回归', (j(r) or {}).get('state') == 'COMPLETED', 'ok')

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 2 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(22) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
