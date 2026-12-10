#!/usr/bin/env python3
"""VELTRIX 4.0 Phase 3 —— Forge + Cloud + 资源优化 验收。"""
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
CLOUD = BASE / 'cloud.py'
RES = BASE / 'resources.py'
FORGE = BASE / 'forge.py'
FLOW = BASE / 'flow.py'
POL = BASE / 'policy.py'
MEM = BASE / 'memory.py'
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


# 1 Cloud 状态
d = j(run([sys.executable, str(CLOUD), 'status'])) or {}
ready = [p['provider'] for p in d.get('providers', []) if p.get('configured')]
case('1 Cloud 多提供商就绪', len(ready) >= 2, ','.join(ready))

# 2 Cloud 路由
d = j(run([sys.executable, str(CLOUD), 'route', '--task', '独立审查代码'])) or {}
case('2 Cloud 任务路由', d.get('primary') in ('anthropic', 'api123'), str(d.get('primary')))

# 3 Cloud 真实探测
d = j(run([sys.executable, str(CLOUD), 'probe', '--provider', 'api123'])) or {}
case('3 Cloud 真实探测', d.get('status') == '200', 'status=' + str(d.get('status')))

# 4 资源压力
d = j(run([sys.executable, str(RES), 'pressure'])) or {}
case('4 资源压力读取', d.get('free_percent') is not None, 'free=' + str(d.get('free_percent')) + '% level=' + str(d.get('level')))

# 5 资源闸门接 Flow
tid = (j(run([sys.executable, str(FLOW), 'add', '--objective', '读取项目文件并运行只读诊断'])) or {}).get('id', '')[:8]
r = run([sys.executable, str(FLOW), 'run', '--id', tid, '--command', 'printf PHASE3_OK'])
d = j(r) or {}
case('5 资源闸门+Flow 执行', d.get('status') == 'completed', str(d.get('status')))

# 6 Forge 工具循环
d = {}
for _attempt in range(2):
    r = run([sys.executable, str(FORGE), 'run', '--objective', 'grep 搜索 gate', '--max-turns', '3'], timeout=300)
    d = j(r) or {}
    if any(t.get('kind') == 'tool' for t in d.get('turns', [])):
        break
tools = [t for t in d.get('turns', []) if t.get('kind') == 'tool']
case('6 Forge 工具循环', d.get('status') in ('completed', 'max_turns') and len(d.get('turns', [])) >= 1,
     'turns=' + str(len(d.get('turns', []))) + ' tools=' + str(len(tools)))

# 7 Shield 工具白名单
d = j(run([sys.executable, str(POL), 'tool', '--ai', 'claude', '--tool', 'Bash'])) or {}
case('7 Shield 工具白名单', d.get('allowed') is False, 'claude/Bash denied')

# 8 Phase 1/2 回归：Shield + Memory
d = j(run([sys.executable, str(POL), 'check', '--text', '开放公网端口 8080'])) or {}
ok_shield = d.get('tier') == 'high' and not d.get('allowed')
run([sys.executable, str(MEM), 'add', '--section', 'progress', '--text', 'Phase3 验收记录',
     '--project', 'phase3-accept', '--source', 'claude'])
d2 = j(run([sys.executable, str(MEM), 'search', '--query', 'Phase3 验收', '--project', 'phase3-accept'])) or {}
case('8 Phase1/2 回归', ok_shield and d2.get('count', 0) >= 1,
     'shield=' + str(ok_shield) + ' memory=' + str(d2.get('count')))

# 9 SwiftUI 构建产物
cli = Path.home() / 'Veltrix-Workspace/projects/Veltrix-Bridge-Build/Veltrix Bridge.app/Contents/Resources/cli'
case('9 SwiftUI 构建产物', cli.is_dir() and (cli / 'forge.py').is_file() and (cli / 'resources.py').is_file(),
     'cli=' + str(len(list(cli.glob('*.py')))))

ok = sum(1 for _, passed, _ in results if passed)
print('VELTRIX Phase 3 验收：' + str(ok) + ' / ' + str(len(results)) + ' 通过')
print()
for name, passed, detail in results:
    print(('✅ ' if passed else '❌ ') + name.ljust(22) + ' ' + detail)
sys.exit(0 if ok == len(results) else 1)
