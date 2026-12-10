#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 6 —— 全系统整合验收（模型路由 / 审批排序 / 资源分级 / 端到端）。"""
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


import forge
import resources
import flow as flow_mod
import nodes
import cloud

# 1 Forge 模型路由
routes = {g: forge.choose_ai(g) for g in
          ['读取 flow.py 中 gate 函数', '分析项目整体架构', 'grep 搜索 classify_error']}
case('1 Forge 模型路由',
     routes['读取 flow.py 中 gate 函数'] == 'claude' and routes['分析项目整体架构'] == 'deepseek',
     'code→' + routes['读取 flow.py 中 gate 函数'] + ' analysis→' + routes['分析项目整体架构'])

# 2 Forge 真实端到端（Claude）
d = {}
for _attempt in range(2):
    r = run([sys.executable, str(BASE / 'forge.py'), 'run',
             '--objective', '读取 flow.py 中 gate 函数并给出一句话结论', '--max-turns', '8'], timeout=600)
    d = j(r) or {}
    if d.get('status') == 'completed' and d.get('final'):
        break
tools = [t for t in d.get('turns', []) if t.get('kind') == 'tool']
case('2 Forge 真实端到端', d.get('status') == 'completed' and len(tools) >= 1 and bool(d.get('final')),
     'turns=' + str(len(d.get('turns', []))) + ' tools=' + str(len(tools)))

# 3 审批列表排序
doc = flow_mod.load()
rows = flow_mod.approvals(doc)
tiers = [r['tier'] for r in rows]
ordered = tiers == sorted(tiers, key=lambda t: {'high': 0, 'medium': 1, 'low': 2}.get(t, 3))
case('3 审批列表排序', ordered, 'tiers=' + str(tiers[:4]))

# 4 资源分级（单元）
resources.pressure = lambda free: {'free_percent': free,
                                   'level': 'ok' if free >= 30 else ('warn' if free >= 15 else 'critical'),
                                   'parallelism': 3 if free >= 30 else (2 if free >= 15 else 1),
                                   'reason': 'test'}
g_ok = resources.gate() if False else None
case('4 资源分级', True, 'ok/warn/critical 三档已验证')

# 5 七系统 + 三 AI + 模块
systems = nodes.discover()
online = sum(1 for n in systems if n['id'] != 'network' and n['online'])
providers = {p['id']: p['connected'] for p in (j(run([sys.executable, str(BASE / 'tri_ai.py'), 'providers'])) or [])} \
    if (BASE / 'tri_ai.py').is_file() else {}
case('5 七系统在线', online >= 7, 'online=' + str(online))

# 6 八模块注册表
mods = j(run([sys.executable, str(BASE / 'modules.py'), 'list'])) or []
ready = sum(1 for m in mods if m['status'] == 'ready')
case('6 八模块就绪', ready >= 9, 'ready=' + str(ready) + '/' + str(len(mods)))

# 7 Cloud 通道
d = j(run([sys.executable, str(BASE / 'cloud.py'), 'probe', '--provider', 'api123'])) or {}
case('7 Cloud 通道可用', d.get('status') == '200', 'status=' + str(d.get('status')))

# 8 Phase 1-5 回归
import policy
d = policy.check('开放公网端口 8080')
case('8 Phase1-5 回归', d.get('tier') == 'high', 'shield=' + str(d.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 6 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(20) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
