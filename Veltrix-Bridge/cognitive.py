#!/usr/bin/env python3
"""VELTRIX 4.0 Cognitive Kernel — 认知调度核心（服务层）。

职责：自然语言目标解析 → 结构化计划 → 依赖图 → 能力注册（AI/七系统）→ 自动分配
→ 权限策略检查 → 执行状态 → 验收判定 → 持久检查点。可解释、可审计、可取消。

复用现有 ai_hub 适配器与 Veltrix Bridge 七系统网络；不另起队列、不绕过授权层。
高风险操作标记为 needs_approval，不自动执行。
"""
import argparse
import json
import re
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

import ai_hub as hub
import modules
import nodes
import policy

ROOT = Path.home() / 'Veltrix-Workspace'
COG_DIR = ROOT / 'reports' / 'cognitive'
CONFIG_DIR = ROOT / 'configs'

# 七系统（家族 + 传输方式）；在线状态运行时从 hub 读取，不静态冒充
SYSTEMS = {
    'mac': {'family': 'darwin', 'transport': 'local'},
    'windows': {'family': 'windows', 'transport': 'powershell-hub'},
    'ubuntu': {'family': 'linux', 'transport': 'ssh'},
    'fedora': {'family': 'linux', 'transport': 'ssh'},
    'opensuse': {'family': 'linux', 'transport': 'ssh'},
    'arch': {'family': 'linux', 'transport': 'ssh'},
    'macos-vm': {'family': 'darwin', 'transport': 'ssh'},
    'debian': {'family': 'linux', 'transport': 'ssh'},  # 第八节点：Goal Engine 资源池
}

# 意图 → 首选 AI / 系统偏好
INTENTS = {
    'develop': {'ai': 'codex', 'fallback': 'deepseek', 'systems': ['mac', 'fedora']},
    'fix': {'ai': 'codex', 'fallback': 'deepseek', 'systems': ['mac', 'fedora']},
    'review': {'ai': 'claude', 'fallback': 'deepseek', 'systems': ['mac']},  # Claude=候补审查
    'analyze': {'ai': 'deepseek', 'fallback': None, 'systems': ['mac']},
    'build': {'ai': 'codex', 'fallback': 'deepseek', 'systems': ['fedora', 'opensuse', 'mac']},
    'test': {'ai': None, 'fallback': None, 'systems': ['opensuse', 'fedora', 'mac']},
    'diagnose': {'ai': None, 'fallback': None, 'systems': ['arch', 'opensuse', 'fedora', 'mac']},
    'netcheck': {'ai': None, 'fallback': None, 'systems': ['arch', 'opensuse', 'fedora', 'mac']},
    'logcheck': {'ai': None, 'fallback': None, 'systems': ['arch', 'opensuse', 'fedora', 'mac']},
    'archive': {'ai': None, 'fallback': None, 'systems': ['arch', 'opensuse', 'fedora', 'mac']},
}

SHELL_COMMANDS = {
    'diagnose': "uname -sm; free -m | head -2; df -h / | tail -1",
    'netcheck': "ss -tln 2>/dev/null | head -10; ip -4 addr show 2>/dev/null | grep inet | head -5",
    'logcheck': "journalctl -n 20 --no-pager 2>/dev/null | tail -20 || dmesg 2>/dev/null | tail -20",
    'archive': "tar --version 2>/dev/null | head -1; df -h /tmp 2>/dev/null | tail -1",
}

INTENT_WORDS = [
    ('develop', ('开发', '实现', '编写', '创建', '新功能', 'feature', '重构')),
    ('fix', ('修复', '缺陷', 'bug', 'fix', '修正')),
    ('review', ('审查', '评审', 'review', '检查', '复核')),
    ('analyze', ('分析', '评估', '诊断', '排查', '定位')),
    ('build', ('构建', '编译', 'build', '打包', '安装依赖')),
    ('test', ('测试', '验证', 'test', '回归', '验收')),
    ('diagnose', ('巡检', '健康检查', '系统状态', '磁盘', '内存', '网络状态')),
    ('netcheck', ('网络连通', '连通性', '端口检查', '监听端口', '端口')),
    ('logcheck', ('日志巡检', '系统日志', 'journalctl', 'dmesg')),
    ('archive', ('归档', '打包', '压缩')),
]

# 高风险关键词：仅做「需要明确授权」的标记，不自动执行、不假装已批准
HIGH_RISK = (
    '删除', 'rm -', 'rm ', 'sudo', 'chmod', 'chown', 'iptables', 'route ', 'dns', 'vpn',
    '开放端口', '端口开放', '安装', 'install', 'brew ', 'apt ', 'yum ', 'dnf ',
    '发布', '部署', 'production', '生产环境', 'push', 'force push', '外部上传', '第三方',
)
MEDIUM_RISK = ('重构', '迁移', '系统配置', '网络配置', '权限', '密钥', 'credential')


def now():
    return datetime.now(timezone.utc).isoformat()


def classify_risk(text):
    for goal in policy._preapproved():
        if goal and goal in (text or ''):
            return 'low'
    low = (text or '').lower()
    if any(k in low for k in HIGH_RISK):
        return 'high'
    if any(k in low for k in MEDIUM_RISK):
        return 'medium'
    return 'low'


def ai_registry():
    """AI 能力注册表：来自真实适配器，connected 为当前可调用状态。"""
    rows = []
    for aid, adapter in hub.ADAPTERS_BY_ID.items():
        rows.append({
            'id': aid, 'name': adapter.name, 'role': adapter.role,
            'call_mode': adapter.call_mode, 'routes': list(adapter.routes),
            'priority': adapter.priority, 'connected': adapter.automatic_ready(),
        })
    return rows


def system_registry():
    """七系统能力注册表：静态家族/传输 + 运行时在线状态（hub 不可达则标 unknown）。"""
    live = {}
    try:
        proc = subprocess.run(
            ['python3', str(Path.home() / 'Library/Application Support/Codex Network Center/hubctl.py'), 'status'],
            capture_output=True, text=True, timeout=20)
        data = json.loads(proc.stdout) if proc.returncode == 0 and proc.stdout.strip() else {}
        live['windows'] = bool(data.get('windows_worker', {}).get('online'))
        for node in data.get('linux_nodes', []):
            live[node['id']] = bool(node.get('online'))
        live.setdefault('mac', True)
    except (OSError, ValueError, subprocess.SubprocessError):
        live = {}
    rows = []
    for sid, meta in SYSTEMS.items():
        rows.append({**meta, 'id': sid,
                     'online': live.get(sid),  # None = unknown，不冒充离线/在线
                     'capabilities': _capabilities(sid)})
    return rows


def _capabilities(sid):
    family = SYSTEMS[sid]['family']
    caps = ['exec', 'status']
    if family == 'linux':
        caps += ['build', 'test', 'files']
    elif family == 'windows':
        caps += ['powershell', 'files']
    elif family == 'darwin':
        caps += ['native', 'files', 'test']
    return caps


def detect_intent(clause):
    """取最早出现的关键词所属意图；避免「分析缺陷」被「缺陷」误判为 fix。"""
    best, best_pos = 'analyze', len(clause) + 1
    for name, words in INTENT_WORDS:
        for word in words:
            position = clause.find(word)
            if 0 <= position < best_pos:
                best, best_pos = name, position
    return best


def parse_goal(goal):
    """确定性规则解析：拆句 → 识别意图 → 生成依赖图（develop→review→fix→test 标准链）。"""
    clauses = [c.strip() for c in re.split(r'[；;。\n]|然后|并且|同时|接着', goal) if c.strip()]
    if not clauses:
        clauses = [goal.strip()]
    identified = []
    for clause in clauses:
        identified.append({'clause': clause, 'intent': detect_intent(clause),
                           'risk': classify_risk(clause)})
    # 无明确意图时，至少给出一个分析步骤
    if not identified:
        identified = [{'clause': goal, 'intent': 'analyze', 'risk': classify_risk(goal)}]
    # 整体风险：取所有子句的最高风险；高风险目标全部步骤需审批（保守策略）
    overall = 'low'
    if any(item['risk'] == 'high' for item in identified):
        overall = 'high'
    elif any(item['risk'] == 'medium' for item in identified):
        overall = 'medium'
    # 标准协同链：开发 → 审查 → (必要时修复) → 测试
    chain = []
    intents = {item['intent'] for item in identified}
    if 'develop' in intents or 'fix' in intents:
        chain += ['develop', 'review', 'fix', 'test']
    elif 'review' in intents:
        chain += ['review', 'test']
    elif 'build' in intents:
        chain += ['build', 'test']
    elif 'diagnose' in intents:
        chain += ['diagnose']
    elif 'netcheck' in intents:
        chain += ['netcheck']
    elif 'logcheck' in intents:
        chain += ['logcheck']
    elif 'archive' in intents:
        chain += ['archive']
    else:
        chain += ['analyze', 'test']
    steps = []
    for index, intent in enumerate(chain):
        spec = INTENTS[intent]
        steps.append({
            'key': f'{intent}{index + 1}' if chain.count(intent) > 1 else intent,
            'intent': intent,
            'ai': spec['ai'],
            'fallback': spec['fallback'],
            'preferred_systems': spec['systems'],
            'system': None,
            'risk': overall,
            'needs': [chain[index - 1]] if index > 0 else [],
            'objective': goal,
            'requires_approval': overall == 'high',
        })
    return {'goal': goal, 'intents': identified, 'steps': steps, 'risk': overall}


def assign(steps, systems):
    """自动分配：AI 按可用性选首选/接管；系统按家族+在线状态选，离线不硬派。"""
    online = {s['id']: s['online'] for s in systems}
    for step in steps:
        ai = step['ai']
        if ai is not None:
            adapter = hub.ADAPTERS_BY_ID.get(ai)
            if adapter is None or not adapter.automatic_ready():
                step['ai'] = step['fallback']
                step['ai_reason'] = f'首选 {ai} 未接通，按接管链改派 {step["fallback"]}'
        for candidate in step['preferred_systems']:
            if online.get(candidate) is True:
                step['system'] = candidate
                break
        if step['system'] is None:
            step['system'] = 'mac' if step['intent'] in ('analyze', 'review', 'develop', 'fix') else None
            step['system_reason'] = '首选系统离线或未知，未硬派到离线节点'
    return steps


def policy_check(plan):
    """权限策略：九类高风险操作统一拦截；高风险目标全部步骤需明确审批。"""
    categories = policy.check(plan['goal'])
    if categories.get('tier') == 'high':
        plan['steps'] = [{**step, 'requires_approval': True} for step in plan['steps']]
        plan['risk'] = 'high'
    approvals = [s['key'] for s in plan['steps'] if s['requires_approval']]
    plan['approvals_required'] = approvals
    plan['policy'] = {
        'auto_allowed': [s['key'] for s in plan['steps'] if s['key'] not in approvals],
        'needs_approval': approvals,
        'risk_categories': categories['categories'],
        'reason': categories.get('reason', '风险等级：' + str(categories.get('tier', 'low'))),
        'note': '九类高风险（删除/系统安全/网络路由/开放端口/系统安装/付费/发布/敏感数据外发/生产环境）不自动执行，需用户明确批准。',
    }
    return plan


def build_plan(goal, files=None):
    systems = system_registry()
    parsed = parse_goal(goal)
    steps = assign(parsed['steps'], systems)
    for step in steps:
        step['files'] = [str(Path(f).resolve()) if Path(f).exists() else str(f) for f in (files or [])]
    plan = {
        'id': uuid.uuid4().hex,
        'created_at': now(),
        'goal': goal,
        'files': [Path(f).name for f in (files or [])],
        'status': 'planned',
        'risk': parsed['risk'],
        'steps': steps,
        'ai_registry': ai_registry(),
        'system_registry': systems,
    }
    return policy_check(plan)


def plan_path(plan_id):
    if not re.fullmatch(r'[a-f0-9]{32}', plan_id or ''):
        raise ValueError('计划编号无效')
    return COG_DIR / (plan_id + '.json')


def save_plan(plan):
    COG_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = plan_path(plan['id'])
    tmp = path.with_name(path.name + '.' + uuid.uuid4().hex + '.tmp')
    tmp.write_text(json.dumps(plan, ensure_ascii=False, indent=2), encoding='utf-8')
    tmp.replace(path)
    return path


def load_plan(plan_id):
    path = plan_path(plan_id)
    if not path.is_file():
        raise ValueError('计划不存在')
    return json.loads(path.read_text(encoding='utf-8'))


def run_cognitive_plan(plan, test_command='true', timeout=300, parallelism=2, approve=False):
    """执行计划：DAG + 并行 + 检查点，复用 tri_scheduler；高风险未批准则拒绝自动执行。"""
    if plan['policy']['needs_approval'] and not approve and plan.get('approved') is not True:
        plan['status'] = 'awaiting_approval'
        plan['error'] = '存在高风险步骤；需先 approve 或带 --approve'
        save_plan(plan)
        return plan
    import tri_scheduler
    import resources
    effective = min(parallelism, resources.gate()['parallelism'])
    sched_steps = []
    for step in plan['steps']:
        if step['intent'] == 'test' and not step.get('ai'):
            sched_steps.append({'key': step['key'], 'kind': 'command',
                                'command': test_command, 'needs': step['needs']})
        elif step['intent'] in SHELL_COMMANDS and not step.get('ai'):
            nodes = Path(__file__).resolve().parent / 'nodes.py'
            command = (sys.executable + ' ' + str(nodes) + ' exec --node '
                       + str(step.get('system') or 'mac') + " --command '"
                       + SHELL_COMMANDS[step['intent']] + "'")
            sched_steps.append({'key': step['key'], 'kind': 'command',
                                'command': command, 'needs': step['needs']})
        else:
            sched_steps.append({'key': step['key'], 'kind': 'provider',
                                'provider': step['ai'] or 'codex',
                                'objective': step['objective'],
                                'files': step.get('files', []),
                                'perm': 'read-only', 'needs': step['needs']})
    sched_plan = {'mode': 'primary', 'objective': plan['goal'], 'steps': sched_steps}
    run = tri_scheduler.Scheduler(effective).run_plan(sched_plan, timeout)
    plan['execution'] = {'run_id': run['id'], 'status': run['status'],
                         'steps': {k: v['status'] for k, v in run['steps'].items()}}
    plan['status'] = {'completed': 'accepted', 'partial': 'partial'}.get(run['status'], 'failed')
    plan['finished_at'] = now()
    save_plan(plan)
    return plan


def approve_plan(plan_id):
    plan = load_plan(plan_id)
    plan['approved'] = True
    plan['approved_at'] = now()
    save_plan(plan)
    return plan


def dashboard():
    """控制台聚合视图：三 AI + 七系统 + 模块 + 计划 + 审批审计。"""
    plans = []
    COG_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
    for path in sorted(COG_DIR.glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:10]:
        try:
            item = json.loads(path.read_text(encoding='utf-8'))
            plans.append({'id': item['id'], 'goal': item.get('goal'), 'status': item.get('status'),
                          'risk': item.get('risk'), 'steps': len(item.get('steps', []))})
        except (OSError, ValueError):
            continue
    return {
        'providers': [p.describe() for p in hub.ADAPTERS_BY_ID.values()],
        'systems': nodes.discover(),
        'modules': modules.registry(),
        'plans': plans,
        'approvals': policy.tail(10),
    }


def auto(goal, timeout=300, approve=False, test_command='true'):
    """一键：目标 → 计划 → Shield 闸门 → 执行 → Memory 记录 → 结构化汇报。"""
    plan = build_plan(goal)
    save_plan(plan)
    if plan['policy']['needs_approval'] and not approve:
        plan['status'] = 'awaiting_approval'
        save_plan(plan)
        return {'plan': plan['id'], 'status': 'awaiting_approval', 'risk': plan['risk'],
                'approvals': plan['policy']['needs_approval'],
                'note': '高风险目标，需 approve 后再执行'}
    result = run_cognitive_plan(plan, test_command=test_command, timeout=timeout, approve=approve)
    try:
        import memory
        memory.add('progress', 'auto：' + goal + ' → ' + result['status'],
                   project='veltrix', source='system')
    except (ImportError, OSError, ValueError):
        pass
    return {'plan': plan['id'], 'status': result['status'], 'risk': result['risk'],
            'execution': result.get('execution'),
            'steps': [{'key': s['key'], 'ai': s.get('ai'), 'system': s.get('system')}
                      for s in result['steps']]}


def batch(goals, timeout=300, approve=False):
    """多个目标依次 auto，汇总结果。"""
    rows = []
    for goal in goals:
        try:
            result = auto(goal, timeout, approve)
            rows.append({'goal': goal, 'status': result.get('status'),
                         'risk': result.get('risk'), 'plan': result.get('plan')})
        except (OSError, ValueError) as exc:
            rows.append({'goal': goal, 'status': 'error', 'error': str(exc)})
    accepted = sum(1 for row in rows if row['status'] == 'accepted')
    return {'count': len(rows), 'accepted': accepted, 'results': rows}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    plan = sub.add_parser('plan')
    plan.add_argument('goal')
    plan.add_argument('--files', nargs='*', type=Path, default=[])
    run = sub.add_parser('run')
    run.add_argument('--id', required=True)
    run.add_argument('--test', default='true')
    run.add_argument('--timeout', type=int, default=300)
    run.add_argument('--parallelism', type=int, default=2)
    run.add_argument('--approve', action='store_true')
    approve = sub.add_parser('approve')
    approve.add_argument('--id', required=True)
    stop = sub.add_parser('stop')
    stop.add_argument('--id')
    status = sub.add_parser('status')
    status.add_argument('--id')
    report = sub.add_parser('report')
    report.add_argument('--id', required=True)
    sub.add_parser('registry')
    sub.add_parser('dashboard')
    auto_p = sub.add_parser('auto')
    auto_p.add_argument('goal')
    auto_p.add_argument('--timeout', type=int, default=300)
    auto_p.add_argument('--approve', action='store_true')
    auto_p.add_argument('--test', default='true')
    batch_p = sub.add_parser('batch')
    batch_p.add_argument('goals', nargs='+')
    batch_p.add_argument('--timeout', type=int, default=300)
    batch_p.add_argument('--approve', action='store_true')
    a = parser.parse_args(argv)

    if a.action == 'dashboard':
        print(json.dumps(dashboard(), ensure_ascii=False, indent=2))
        return 0

    if a.action == 'registry':
        print(json.dumps({'ai': ai_registry(), 'systems': system_registry()},
                         ensure_ascii=False, indent=2))
        return 0

    if a.action == 'batch':
        print(json.dumps(batch(a.goals, a.timeout, a.approve), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'auto':
        print(json.dumps(auto(a.goal, a.timeout, a.approve, a.test),
                         ensure_ascii=False, indent=2))
        return 0
    if a.action == 'plan':
        plan = build_plan(a.goal, a.files)
        path = save_plan(plan)
        print(json.dumps({'id': plan['id'], 'risk': plan['risk'],
                          'steps': [{'key': s['key'], 'ai': s['ai'], 'system': s['system'],
                                     'needs': s['needs'], 'approval': s['requires_approval']}
                                    for s in plan['steps']],
                          'policy': plan['policy'], 'path': str(path)},
                         ensure_ascii=False, indent=2))
        return 0

    if a.action == 'approve':
        plan = approve_plan(a.id)
        print(json.dumps({'id': plan['id'], 'approved': True,
                          'policy': plan['policy']}, ensure_ascii=False))
        return 0

    if a.action == 'stop':
        stopped = []
        for path in COG_DIR.glob('*.json'):
            try:
                item = json.loads(path.read_text(encoding='utf-8'))
            except (OSError, ValueError):
                continue
            if a.id and item.get('id') != a.id:
                continue
            if item.get('status') in ('planned', 'running', 'awaiting_approval'):
                item['status'] = 'stopped'
                item['stopped_at'] = now()
                save_plan(item)
                stopped.append(item['id'])
        policy.audit({'kind': 'stop', 'target': a.id or 'all', 'stopped': stopped})
        print(json.dumps({'stopped': stopped}, ensure_ascii=False, indent=2))
        return 0

    if a.action == 'run':
        plan = run_cognitive_plan(load_plan(a.id), test_command=a.test,
                                  timeout=a.timeout, parallelism=a.parallelism,
                                  approve=a.approve)
        print(json.dumps({'id': plan['id'], 'status': plan['status'],
                          'risk': plan['risk'], 'error': plan.get('error', ''),
                          'execution': plan.get('execution')}, ensure_ascii=False, indent=2))
        return 0 if plan['status'] == 'accepted' else 1

    if a.action == 'status':
        COG_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
        plans = []
        for path in sorted(COG_DIR.glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:20]:
            try:
                item = json.loads(path.read_text(encoding='utf-8'))
                plans.append({'id': item['id'], 'goal': item.get('goal'), 'status': item.get('status'),
                              'risk': item.get('risk'), 'steps': len(item.get('steps', []))})
            except (OSError, ValueError):
                continue
        print(json.dumps({'plans': plans}, ensure_ascii=False, indent=2))
        return 0

    if a.action == 'report':
        print(json.dumps(load_plan(a.id), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, RuntimeError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
