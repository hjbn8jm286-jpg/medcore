#!/usr/bin/env python3
"""CORTEX C3 · 多层认知 L1–L6 + 动态注意力调度。"""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
ATTN = ROOT / 'aos' / 'cortex' / 'attention.json'
DECISIONS = ROOT / 'aos' / 'cortex' / 'decisions.jsonl'

LEVELS = ('L1', 'L2', 'L3', 'L4', 'L5', 'L6')


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)


def choose_level(objective: str) -> dict:
    t = (objective or '').strip()
    score = 0
    reasons = []
    checks = [
        (r'^(ls|pwd|help|/|检查.*状态|资源)', 0, 'deterministic'),
        (r'修复|查询|解释|小改', 1, 'single_ai'),
        (r'联合|三个|协作|交接', 3, 'multi_ai'),
        (r'架构|规划|重构|迁移|设计', 4, 'deep_plan'),
        (r'多方案|隔离实验|竞争实现|攻坚', 5, 'experiment'),
        (r'长期|跨项目|战略|平台|从零.*完整', 6, 'strategy'),
    ]
    level_n = 2
    for rx, lv, tag in checks:
        if re.search(rx, t, re.I):
            if lv == 0:
                level_n = 1
                reasons.append(tag)
                break
            if lv > level_n:
                level_n = lv
                reasons.append(tag)
            score += lv
    # 简单任务不得无故抬级
    if len(t) < 12 and level_n > 2:
        level_n = 2
        reasons.append('short_objective_cap_L2')
    level = f'L{level_n}'
    return {'level': level, 'score': score, 'reasons': reasons, 'objective': t}


def route(objective: str, *, source: str = 'cortex') -> dict:
    """按层级路由到确定性工具 / Nexus / TITAN。"""
    sel = choose_level(objective)
    level = sel['level']
    result = {'ok': True, 'selection': sel, 'source': source, 'at': now()}

    if level == 'L1':
        # 确定性：能力列表 / 资源快照 / help
        if re.search(r'能力|没有充分|工具', objective):
            from aos_cortex_registry import list_capabilities, scan_host
            scan_host()
            result['action'] = list_capabilities(underused_only=True)
        else:
            from aos_cortex_sense import snapshot_events
            result['action'] = snapshot_events()
        result['reply'] = _fmt_l1(result['action'])
    elif level == 'L2':
        from aos_nexus import handle_nl
        result['action'] = handle_nl(objective, source=f'cortex:{source}')
        result['reply'] = (result['action'] or {}).get('reply')
    elif level == 'L3':
        from aos_titan_team import form_team
        from aos_nexus_bus import send
        team = form_team('cortex-l3', phase='build')
        send('system', team['team']['separation']['implementer'], 'assist',
             f'L3 collab: {objective[:300]}', project_id='cortex-l3',
             dedupe_key=f'cortex-l3:{uuid.uuid4().hex[:8]}')
        result['action'] = team
        result['reply'] = f"L3 多 AI 协作已组建 {team['team']['id']}：{team['team']['roles']}"
    elif level == 'L4':
        from aos_titan_goal import plan_strategy
        eng = plan_strategy(objective)
        result['action'] = {'engine': eng['engine']['id']}
        result['reply'] = f"L4 深度规划已创建工程 {eng['engine']['id']}"
    elif level == 'L5':
        from aos_titan_deep import start_siege
        from aos_titan_arch import propose_architectures
        props = propose_architectures(objective)
        siege = start_siege(objective, project_id='cortex-l5', evidence={'proposals': props})
        result['action'] = {'siege': siege['siege']['id'], 'selected': props.get('selected')}
        result['reply'] = f"L5 隔离攻坚 {siege['siege']['id']}；方案按证据选择：{props.get('selected',{}).get('title')}"
    else:  # L6
        from aos_titan import handle_complex
        result['action'] = handle_complex(objective, source=f'cortex:{source}')
        result['reply'] = (result['action'] or {}).get('reply') or f"L6 战略工程已受理"

    # log
    DECISIONS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with DECISIONS.open('a', encoding='utf-8') as f:
        f.write(json.dumps({'at': now(), 'level': level, 'objective': objective[:300],
                            'reasons': sel['reasons']}, ensure_ascii=False) + '\n')
    return result


def _fmt_l1(action: dict) -> str:
    if not isinstance(action, dict):
        return str(action)[:500]
    if 'items' in action:
        lines = ['未充分利用的能力：']
        for i in action.get('items', [])[:12]:
            lines.append(f"· {i.get('name')} ({i.get('id')}) — {i.get('how')}")
        if len(lines) == 1:
            lines.append('（暂无标记为 underused 的项）')
        return '\n'.join(lines)
    if 'events' in action:
        return f"环境感知：{action.get('n')} 条事件；种类：{', '.join((action.get('state') or {}).get('kinds') or [])}"
    return json.dumps(action, ensure_ascii=False)[:800]


def attention_tick() -> dict:
    """动态注意力：按价值/紧急/预算/压力选下一步，禁止无价值忙碌。"""
    candidates = []
    try:
        from aos_titan_goal import list_engines, resume
        for e in list_engines(limit=8):
            if e.get('status') == 'completed':
                continue
            pr = e.get('progress') or {}
            open_ms = (pr.get('milestones_total') or 0) - (pr.get('milestones_done') or 0)
            ready = resume(e['id']).get('ready') or e.get('parallel_ready') or []
            if not ready and open_ms <= 0:
                continue
            value = 3 + min(3, open_ms)
            candidates.append({
                'kind': 'engine', 'id': e.get('id'), 'title': e.get('objective', '')[:80],
                'value': value, 'ready': ready[:1],
            })
    except Exception:
        pass
    try:
        from aos_nexus_handoff import list_pending
        for h in list_pending(limit=5).get('handoffs', []):
            candidates.append({
                'kind': 'handoff', 'id': h.get('id'), 'title': h.get('2_goal', '')[:80],
                'value': 5, 'ready': [{'title': 'accept handoff'}],
            })
    except Exception:
        pass
    try:
        from aos_cortex_registry import list_capabilities
        unused = list_capabilities(underused_only=True).get('items') or []
        if unused:
            candidates.append({
                'kind': 'underused_cap', 'id': unused[0]['id'],
                'title': f"发掘能力 {unused[0]['name']}", 'value': 2,
                'ready': [{'title': 'probe/use capability'}],
            })
    except Exception:
        pass

    # resource gate: reduce value of heavy work under pressure
    try:
        import resources
        snap = resources.snapshot()
        mem = snap.get('memory') or {}
        level = mem.get('level')
        if level in ('warn', 'critical'):
            for c in candidates:
                if c['kind'] == 'engine':
                    c['value'] = max(1, c['value'] - 2)
    except Exception:
        level = None

    candidates.sort(key=lambda x: -x['value'])
    # 不制造无价值任务
    focus = candidates[0] if candidates else None
    state = {
        'at': now(),
        'pressure': level,
        'candidates': candidates[:8],
        'focus': focus,
        'policy': 'no_busywork; preempt_by_value; release_when_done',
    }
    _write(ATTN, state)
    return {'ok': True, 'attention': state}
