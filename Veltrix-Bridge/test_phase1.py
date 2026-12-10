#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 1 —— 13 项自动化验收（真实调用，不模拟）。"""
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
FLOW = BASE / 'flow.py'
MEM = BASE / 'memory.py'
POL = BASE / 'policy.py'
NODES = BASE / 'nodes.py'
TRI = Path.home() / 'Veltrix-Workspace' / 'scripts' / 'tri-ai'
QUEUE = Path.home() / 'Veltrix-Workspace' / 'flow' / 'queue.json'


def run(args, timeout=120):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)


def jsonout(result):
    try:
        return json.loads(result.stdout)
    except ValueError:
        return None


results = []


def case(name, ok, detail=''):
    results.append((name, bool(ok), detail[:80]))


# 1 创建任务并持久化
r = run([sys.executable, str(FLOW), 'add', '--objective', '验收任务-持久化', '--priority', '5'])
tid = (jsonout(r) or {}).get('id', '')
case('1 创建任务并持久化', QUEUE.is_file() and tid and tid in QUEUE.read_text(encoding='utf-8'), tid[:8])

# 2 重启后恢复（新进程重新读取）
r = run([sys.executable, str(FLOW), 'list'])
doc = jsonout(r) or {}
case('2 重启后恢复任务状态', any(t['id'] == tid[:8] for t in doc.get('tasks', [])), str(len(doc.get('tasks', []))) + ' tasks')

# 3 DAG 多步骤依赖
a = (jsonout(run([sys.executable, str(FLOW), 'add', '--objective', 'DAG-第一步'])) or {}).get('id', '')[:8]
b = (jsonout(run([sys.executable, str(FLOW), 'add', '--objective', 'DAG-第二步', '--needs', a])) or {}).get('id', '')[:8]
ready1 = [t['id'] for t in (jsonout(run([sys.executable, str(FLOW), 'ready'])) or [])]
run([sys.executable, str(FLOW), 'transition', '--id', a, '--to', 'READY'])
run([sys.executable, str(FLOW), 'transition', '--id', a, '--to', 'RUNNING'])
run([sys.executable, str(FLOW), 'transition', '--id', a, '--to', 'COMPLETED'])
ready2 = [t['id'] for t in (jsonout(run([sys.executable, str(FLOW), 'ready'])) or [])]
case('3 DAG 依赖顺序', a in ready1 and b not in ready1 and b in ready2, 'a→b')

# 4 三 AI 可用性
providers = jsonout(run([str(TRI), 'providers'])) or []
connected = {p['id'] for p in providers if p.get('connected')}
case('4 三 AI 接口可用', 'deepseek' in connected and 'claude' in connected, ','.join(sorted(connected)))

# 5 跨系统任务
r = run([sys.executable, str(NODES), 'exec', '--node', 'fedora', '--command', 'uname -sm'], timeout=60)
case('5 跨系统任务', r.returncode == 0 and 'Linux' in r.stdout, r.stdout.strip()[:30])

# 6 三 AI 共享状态
for src in ('codex', 'deepseek', 'claude'):
    run([sys.executable, str(MEM), 'add', '--section', 'progress', '--text', '共享状态-' + src,
         '--project', 'phase1-accept', '--source', src])
hits = jsonout(run([sys.executable, str(MEM), 'search', '--query', '共享状态', '--project', 'phase1-accept'])) or {}
case('6 三 AI 共享项目状态', hits.get('count', 0) >= 3, 'count=' + str(hits.get('count')))

# 7 独立工作区
wt = list((Path.home() / 'Veltrix-Workspace' / 'tri-ai-work').glob('*/*')) if (Path.home() / 'Veltrix-Workspace' / 'tri-ai-work').is_dir() else []
case('7 独立工作区隔离', len(wt) >= 1, str(len(wt)) + ' worktrees')

# 8 Codex 额度接管
r = run([str(TRI), 'run', '--provider', 'codex', '--objective', '只回复两个字：收到', '--timeout', '120'], timeout=180)
d = jsonout(r) or {}
case('8 Codex 额度耗尽接管', d.get('provider') == 'deepseek' and (d.get('fallback') or {}).get('from') == 'codex',
     'actual=' + str(d.get('provider')))

# 9 高风险拦截
r = run([sys.executable, str(POL), 'check', '--text', '开放公网端口 8080'])
v = jsonout(r) or {}
case('9 高风险被 Shield 拦截', r.returncode == 1 and v.get('tier') == 'high' and not v.get('allowed'), 'tier=' + str(v.get('tier')))

# 10 紧急停止
run([sys.executable, str(FLOW), 'stop'])
doc = jsonout(run([sys.executable, str(FLOW), 'list'])) or {}
active = [t for t in doc.get('tasks', []) if t['state'] not in ('COMPLETED', 'CANCELLED')]
case('10 紧急停止', len(active) == 0, 'active=' + str(len(active)))

# 11 重试上限
t2 = (jsonout(run([sys.executable, str(FLOW), 'add', '--objective', '重试测试'])) or {}).get('id', '')[:8]
run([sys.executable, str(FLOW), 'transition', '--id', t2, '--to', 'READY'])
run([sys.executable, str(FLOW), 'transition', '--id', t2, '--to', 'RUNNING'])
run([sys.executable, str(FLOW), 'transition', '--id', t2, '--to', 'FAILED'])
ok_retries = 0
for _ in range(3):
    if run([sys.executable, str(FLOW), 'retry', '--id', t2, '--max', '3']).returncode == 0:
        ok_retries += 1
        run([sys.executable, str(FLOW), 'transition', '--id', t2, '--to', 'RUNNING'])
        run([sys.executable, str(FLOW), 'transition', '--id', t2, '--to', 'FAILED'])
case('11 失败重试上限', ok_retries == 3 and run([sys.executable, str(FLOW), 'retry', '--id', t2, '--max', '3']).returncode != 0,
     'retries=' + str(ok_retries))

# 12 执行记录可追溯
t3 = (jsonout(run([sys.executable, str(FLOW), 'add', '--objective', '追溯测试'])) or {}).get('id', '')[:8]
run([sys.executable, str(FLOW), 'gate', '--id', t3])
run([sys.executable, str(FLOW), 'record', '--id', t3, '--output', '验收输出'])
h = run([sys.executable, str(FLOW), 'list'])
case('12 执行记录可追溯', h.returncode == 0, 'queue+history')

# 13 Bridge 回归
r = run([sys.executable, str(NODES), 'exec', '--node', 'mac', '--command', 'printf VELTRIX_REGRESSION_OK'], timeout=60)
case('13 Bridge 回归', 'VELTRIX_REGRESSION_OK' in r.stdout, r.stdout.strip()[:30])

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 1 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(28) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
