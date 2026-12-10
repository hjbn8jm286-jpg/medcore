#!/usr/bin/env python3
"""VELTRIX AOS · 十二种运行模式选择器（复用 flow / tri_scheduler / ai_hub / resources）。

不另建队列。决策可解释、可审计；资源未知标 unknown；禁止虚构节点/额度。
"""
from __future__ import annotations

import argparse
import json
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
AOS = ROOT / 'aos'
DECISIONS = AOS / 'decisions'

# AOS Mode → 现有引擎绑定（证据：tri_scheduler / flow / ai_hub / autonomy）
MODES = {
    '01_speed': {
        'name': '极速模式',
        'engine': 'ai_hub.run_adapter_task',
        'binding': '单 AI 自动路径；默认选 usable 且优先级最高者',
        'existing': ['ai_hub.probe_ai', 'tri_scheduler.primary(develop only)'],
    },
    '02_parallel': {
        'name': '并行模式',
        'engine': 'tri_scheduler.parallel',
        'binding': '独立子任务 + 隔离工作区；受 resources.gate().parallelism 限制',
        'existing': ['tri_scheduler.build_parallel_plan'],
    },
    '03_pipeline': {
        'name': '流水线模式',
        'engine': 'flow.DAG + tri_scheduler.primary',
        'binding': 'flow 依赖图串联：规划→开发→测试→审查→交付',
        'existing': ['flow.create/needs', 'tri_scheduler.build_primary_plan'],
    },
    '04_joint': {
        'name': '联合攻坚模式',
        'engine': 'tri_scheduler.primary analyze/review 并行步',
        'binding': '多 AI 独立分析后由指挥官择优；限制讨论轮次',
        'existing': ['tri_scheduler.build_primary_plan analyze+review'],
    },
    '05_cross_review': {
        'name': '交叉审核模式',
        'engine': 'ai_hub export/review + inspector',
        'binding': '执行者 ≠ 审查者；重大任务需测试证据',
        'existing': ['ai_hub handoff/review', 'cognitive approve'],
    },
    '06_relay': {
        'name': '接力模式',
        'engine': 'tri_scheduler.continuity + FALLBACK_CHAIN',
        'binding': '额度耗尽/失败按检查点接管，不重做已完成步',
        'existing': ['ai_hub.FALLBACK_CHAIN', 'tri_scheduler.continuity'],
    },
    '07_unattended': {
        'name': '无人值守模式',
        'engine': 'autonomy + flow',
        'binding': '授权范围内循环；高风险 WAITING_APPROVAL',
        'existing': ['autonomy.py', 'flow.WAITING_APPROVAL'],
    },
    '08_economy': {
        'name': '经济模式',
        'engine': 'ai_hub deepseek/deterministic tools',
        'binding': '优先低成本模型与脚本；减少 VM 启动',
        'existing': ['resources.gate', 'ai_hub deepseek'],
    },
    '09_full_force': {
        'name': '全力攻坚模式',
        'engine': 'tri_scheduler.parallel max + multi-node',
        'binding': '仍受内存/温度/费用/权限硬限制；swap warn 时拒绝',
        'existing': ['resources.gate', 'lease'],
    },
    '10_cross_system': {
        'name': '跨系统协同模式',
        'engine': 'bridge orchestrate + Node Fabric',
        'binding': '按节点能力档案拆分构建/验证',
        'existing': ['orchestrator.py', 'bridge resources'],
    },
    '11_compete': {
        'name': '竞争验证模式',
        'engine': 'tri_scheduler.parallel isolated + merge approval',
        'binding': '隔离实现，测试择优；禁止未验证直接合并',
        'existing': ['tri_scheduler merge approval'],
    },
    '12_maintain': {
        'name': '自动维护模式',
        'engine': 'autonomy + vos kernel jobs',
        'binding': '健康检查/日志/备份；恢复受熔断约束',
        'existing': ['autonomy.py', 'vos_kernel'],
    },
}


def now():
    return datetime.now(timezone.utc).isoformat()


def live_context():
    """采集真实上下文；失败字段标 unknown，不虚构。"""
    ctx = {
        'probed_at': now(),
        'pressure': 'unknown',
        'parallelism': 'unknown',
        'swap_percent': 'unknown',
        'ai': {},
        'nodes_online': 'unknown',
    }
    try:
        import resources
        snap = resources.snapshot() if hasattr(resources, 'snapshot') else None
        gate = resources.gate() if hasattr(resources, 'gate') else {}
        mem = (snap or {}).get('memory') or gate.get('state') or {}
        ctx['pressure'] = mem.get('level') or 'unknown'
        ctx['parallelism'] = gate.get('parallelism', mem.get('parallelism', 'unknown'))
        ctx['swap_percent'] = (snap or {}).get('swap', {}).get('used_percent', mem.get('swap_percent', 'unknown'))
        ctx['gate_reason'] = mem.get('reason') or ''
        ctx['allow_vm_start'] = gate.get('allow_vm_start')
        ctx['allow_full_force'] = gate.get('allow_full_force')
    except Exception as exc:  # noqa: BLE001 — 如实记录
        ctx['pressure_error'] = str(exc)[:160]
    try:
        import ai_hub
        for aid, adapter in ai_hub.ADAPTERS_BY_ID.items():
            ctx['ai'][aid] = {
                'connected': bool(adapter.automatic_ready()),
                'call_mode': adapter.call_mode,
                'priority': adapter.priority,
            }
    except Exception as exc:  # noqa: BLE001
        ctx['ai_error'] = str(exc)[:160]
    try:
        import subprocess
        bridge = Path(__file__).with_name('vos.py')
        out = subprocess.run([sys.executable, str(bridge), 'status'],
                             capture_output=True, text=True, timeout=30)
        if out.returncode == 0:
            data = json.loads(out.stdout)
            ctx['nodes_online'] = data.get('nodes', {}).get('online', 'unknown')
            ctx['vos_ai'] = data.get('ai')
            ctx['kernel_paused'] = data.get('kernel', {}).get('paused')
    except Exception as exc:  # noqa: BLE001
        ctx['nodes_error'] = str(exc)[:160]
    return ctx


def select_mode(objective: str, *, prefer: str | None = None,
                priority: str = 'normal', risk: str = 'low',
                needs_review: bool = False, multi_node: bool = False,
                unattended: bool = False) -> dict:
    """可解释模式选择。prefer 可强制指定 Mode ID（如 08_economy）。"""
    ctx = live_context()
    reasons = []
    mode = prefer

    if mode and mode not in MODES:
        raise ValueError('未知模式：' + mode)

    if not mode:
        swap = ctx.get('swap_percent')
        pressure = ctx.get('pressure')
        forced = bool(ctx.get('allow_full_force') and ctx.get('allow_vm_start') and
                      (Path.home() / 'Veltrix-Workspace' / 'aos' / 'control' / 'FORCE_VM_START').is_file())
        if forced and (priority in ('high', 'critical') or unattended):
            mode = '09_full_force' if priority == 'critical' else '01_speed'
            reasons.append('用户 FORCE_VM_START 全权授权 → 允许突破高 swap 经济门禁')
        elif (not forced) and (pressure == 'warn' or (isinstance(swap, (int, float)) and swap >= 80)):
            mode = '08_economy'
            reasons.append('主机压力/高 swap → 经济模式，避免全力攻坚与过多并行')
        elif multi_node:
            mode = '10_cross_system'
            reasons.append('显式跨系统需求')
        elif unattended:
            mode = '07_unattended'
            reasons.append('用户授权无人值守')
        elif needs_review or priority == 'critical':
            mode = '05_cross_review'
            reasons.append('需要独立审查或关键优先级')
        elif priority == 'high' and risk == 'high':
            mode = '04_joint'
            reasons.append('高优先级复杂问题 → 联合攻坚')
        else:
            # 简单启发式：短目标极速，否则流水线
            if len(objective.strip()) < 80 and not needs_review:
                mode = '01_speed'
                reasons.append('短目标且无审查要求 → 极速单 AI')
            else:
                mode = '03_pipeline'
                reasons.append('默认流水线（flow DAG + primary）')

    # 全力攻坚硬门禁（用户 FORCE_VM_START 时可突破）
    if mode == '09_full_force':
        forced = (Path.home() / 'Veltrix-Workspace' / 'aos' / 'control' / 'FORCE_VM_START').is_file()
        if not forced and (ctx.get('allow_full_force') is False or ctx.get('pressure') in ('warn', 'critical')):
            reasons.append('拒绝全力攻坚：资源门禁 allow_full_force=false 或压力过高 → 经济模式')
            mode = '08_economy'
        elif forced:
            reasons.append('全力攻坚：用户已放置 FORCE_VM_START 授权')

    # 选择执行 AI（仅 automatic + connected）
    ai = ctx.get('ai') or {}
    usable = sorted(
        [(k, v) for k, v in ai.items() if v.get('connected') and v.get('call_mode') == 'automatic'],
        key=lambda kv: (kv[1].get('priority') is None, kv[1].get('priority') or 99),
    )
    if mode == '08_economy':
        # 经济模式：仍优先低成本 DeepSeek；Cursor 升为主力后作次选；Claude 候补不进默认优选
        if any(k == 'deepseek' for k, _ in usable):
            preferred_ai = 'deepseek'
            reasons.append('经济模式优先 DeepSeek（低成本）')
        elif any(k == 'cursor' for k, _ in usable):
            preferred_ai = 'cursor'
            reasons.append('经济模式：DeepSeek 不可用 → Cursor 主力')
        else:
            preferred_ai = next((k for k, _ in usable if k != 'claude'), None) or (usable[0][0] if usable else None)
            reasons.append('经济模式次选可用自动 AI（跳过候补 Claude）')
    else:
        # 默认按 priority：Cursor(1) > Codex(2) > DeepSeek(3)；Claude(None) 候补靠后
        preferred_ai = next((k for k, _ in usable if k != 'claude'), None)
        if preferred_ai is None and usable:
            preferred_ai = usable[0][0]
            reasons.append('仅候补 Claude 可用')
        elif preferred_ai:
            reasons.append('选用已接通自动路径 AI（主力优先）：' + preferred_ai)
        else:
            reasons.append('无自动 AI 可用 → 将走 handoff 或等待')

    decision = {
        'id': uuid.uuid4().hex,
        'at': now(),
        'objective': objective,
        'mode': mode,
        'mode_name': MODES[mode]['name'],
        'engine': MODES[mode]['engine'],
        'preferred_ai': preferred_ai,
        'usable_ai': [k for k, _ in usable],
        'reasons': reasons,
        'context': {
            'pressure': ctx.get('pressure'),
            'swap_percent': ctx.get('swap_percent'),
            'parallelism': ctx.get('parallelism'),
            'nodes_online': ctx.get('nodes_online'),
            'gate_reason': ctx.get('gate_reason', ''),
        },
        'inputs': {
            'prefer': prefer, 'priority': priority, 'risk': risk,
            'needs_review': needs_review, 'multi_node': multi_node, 'unattended': unattended,
        },
    }
    return decision


def save_decision(decision: dict) -> Path:
    DECISIONS.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = DECISIONS / (decision['id'] + '.json')
    path.write_text(json.dumps(decision, ensure_ascii=False, indent=2), encoding='utf-8')
    latest = DECISIONS / 'LATEST.json'
    latest.write_text(json.dumps(decision, ensure_ascii=False, indent=2), encoding='utf-8')
    return path


def enqueue_flow(objective: str, decision: dict, priority: int = 5) -> dict:
    """将决策写入 flow 队列（不自动执行高风险）。"""
    import flow
    doc = flow.load()
    task = flow.create(
        doc,
        objective='[AOS ' + decision['mode'] + '] ' + objective,
        needs=[],
        priority=priority,
        irreversible=False,
    )
    task['aos_mode'] = decision['mode']
    task['aos_decision'] = decision['id']
    task['preferred_ai'] = decision.get('preferred_ai')
    flow.save(doc)
    return {'flow_task_id': task['id'], 'state': task['state']}


def main(argv=None):
    parser = argparse.ArgumentParser(description='VELTRIX AOS 运行模式选择器')
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('list', help='列出十二种模式及现有引擎绑定')
    p = sub.add_parser('select', help='基于真实上下文选择模式并落盘决策')
    p.add_argument('--objective', required=True)
    p.add_argument('--prefer', choices=sorted(MODES.keys()))
    p.add_argument('--priority', choices=['low', 'normal', 'high', 'critical'], default='normal')
    p.add_argument('--risk', choices=['low', 'medium', 'high'], default='low')
    p.add_argument('--needs-review', action='store_true')
    p.add_argument('--multi-node', action='store_true')
    p.add_argument('--unattended', action='store_true')
    p.add_argument('--enqueue', action='store_true', help='写入 flow 队列（不自动跑重任务）')
    p.add_argument('--dispatch-min', action='store_true',
                   help='对经济/极速模式执行最小只读 AI 探测（消耗少量额度）')
    a = parser.parse_args(argv)

    if a.action == 'list':
        print(json.dumps(MODES, ensure_ascii=False, indent=2))
        return

    decision = select_mode(
        a.objective, prefer=a.prefer, priority=a.priority, risk=a.risk,
        needs_review=a.needs_review, multi_node=a.multi_node, unattended=a.unattended,
    )
    path = save_decision(decision)
    result = {'decision': decision, 'saved': str(path)}

    if a.enqueue:
        result['flow'] = enqueue_flow(a.objective, decision)

    if a.dispatch_min and decision['mode'] in ('01_speed', '08_economy'):
        import ai_hub
        provider = decision.get('preferred_ai') or 'deepseek'
        if not ai_hub.ADAPTERS_BY_ID.get(provider) or not ai_hub.ADAPTERS_BY_ID[provider].automatic_ready():
            result['dispatch'] = {'status': 'skipped', 'reason': 'preferred AI not connected'}
        else:
            task = ai_hub.new_adapter_task(
                provider,
                'AOS 模式验证（只读）：用一句话确认你已收到目标——' + a.objective[:120],
                [], mode='read-only', timeout=120,
            )
            out = ai_hub.run_adapter_task(task)
            result['dispatch'] = {
                'provider': provider,
                'task_id': out.get('id'),
                'status': out.get('status'),
                'error': (out.get('error') or '')[:200],
                'duration_ms': out.get('duration_ms'),
            }

    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
