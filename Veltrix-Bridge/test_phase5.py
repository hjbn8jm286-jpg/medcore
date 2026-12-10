#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 5 —— 通道冗余 + Forge 加固 + 网络实测 验收。"""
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
import nodes
import cloud
import flow as flow_mod
import policy

# 1 Forge JSON 解析加固（单元）
c1 = forge._extract_json('想一下 {"tool":"grep","args":{"pattern":"x"}} 再总结 {"final":"结论"}')
c2 = forge._extract_json('no json at all')
c3 = forge._extract_json('分析 {"note":"示例"} 最终 {"tool":"glob","args":{"pattern":"*.py"}}')
case('1 Forge JSON 解析加固',
     c1 == {'final': '结论'} and c2 is None and c3.get('tool') == 'glob',
     'final/None/tool')

# 2 Forge 无 JSON 重试机制（真实调用一次，检查 turns 记录）
r = run([sys.executable, str(BASE / 'forge.py'), 'run', '--ai', 'deepseek',
         '--objective', 'grep 搜索 gate', '--max-turns', '2'], timeout=300)
d = j(r) or {}
case('2 Forge 无JSON重试机制', len(d.get('turns', [])) >= 1, 'turns=' + str(len(d.get('turns', []))))

# 3 网络 shared_folder 读写
nodes_list = nodes.discover()
net = next((n for n in nodes_list if n['id'] == 'network'), {})
sf = net.get('shared_folder', {})
case('3 网络 shared_folder 读写', sf.get('readable') is True and sf.get('writable') is True,
     'r=' + str(sf.get('readable')) + ' w=' + str(sf.get('writable')))

# 4 备用中转通道
providers = {p['provider']: p for p in cloud.status()['providers']}
case('4 备用中转通道', 'api123-2' in providers, 'api123-2 present')

# 5 Shield 高风险入队
doc = flow_mod.load()
task = flow_mod.create(doc, '开放公网端口 8080', priority=8)
flow_mod.save(doc)
flow_mod.gate(doc, task['id'])
flow_mod.save(doc)
state = doc['tasks'][task['id']]['state']
case('5 Shield 高风险入队', state == 'WAITING_APPROVAL', 'state=' + state)

# 6 Phase 1-4 回归
d6 = policy.check('开放公网端口 8080')
d6b = policy.tool_allowed('claude', 'Bash')
case('6 Phase1-4 回归', d6.get('tier') == 'high' and d6b.get('allowed') is False,
     'shield=' + str(d6.get('tier')))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 5 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(24) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
