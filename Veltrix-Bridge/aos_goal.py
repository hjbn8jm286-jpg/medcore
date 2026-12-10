#!/usr/bin/env python3
"""VELTRIX AOS · 统一 Goal Engine（G0）。

一句话目标 → cognitive 计划 → policy 独立风险 → aos_modes 十二模式 →
动态 AI（Codex/Cursor/DeepSeek）+ 八节点池 → 中低风险自动 / 高风险·未知单次审批 →
持久化、续跑、回执、学习。禁止 AI 自行降风险；复用现有模块，不另建队列。
"""
from __future__ import annotations

import argparse
import json
import os
import re
import time
import uuid
from datetime import datetime, timezone, timedelta
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
AOS = ROOT / 'aos'
GOALS = AOS / 'goals'
APPROVALS = GOALS / 'approvals'
LEARNING = GOALS / 'learning.json'
RECEIPTS = AOS / 'receipts' / 'goal-engine'

POOL_NODES = ('mac', 'windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch', 'debian')
DYNAMIC_AIS = ('cursor', 'codex', 'deepseek')  # 充分利用已验证自动路径；Claude 仅 fallback


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write_json(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_name(path.name + '.' + uuid.uuid4().hex[:8] + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def load_learning() -> dict:
    if LEARNING.is_file():
        try:
            return json.loads(LEARNING.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'ai': {}, 'nodes': {}, 'modes': {}, 'updated_at': None}


def save_learning(doc: dict) -> None:
    doc['updated_at'] = now()
    _write_json(LEARNING, doc)


def record_outcome(kind: str, key: str, ok: bool) -> None:
    doc = load_learning()
    bucket = doc.setdefault(kind, {})
    row = bucket.setdefault(key, {'ok': 0, 'fail': 0})
    row['ok' if ok else 'fail'] += 1
    save_learning(doc)


def detect_domains(text: str) -> list[str]:
    t = text or ''
    domains = []
    if re.search(r'MedCore|题库|隔离\s*QA|medcore|教材|题库资源', t, re.I):
        domains.append('medcore')
    if re.search(r'Debian|SSH|节点|虚拟机|UTM|Parallels|macos-vm|ubuntu|fedora|资源|swap|lease', t, re.I):
        domains.append('infra')
    if re.search(r'代码|编译|修复|bug|测试|重构|实现|开发|PR|commit|python|swift', t, re.I):
        domains.append('dev')
    if not domains:
        domains = ['general']
    return domains


def risk_engine(text: str) -> dict:
    """独立策略引擎：以 policy 词表为准；AI 不得改写 tier。

    规则（用户批准）：
    - high → 暂停审批（即使 preapproved 命中也不降级）
    - unclassified/未知 → 暂停审批
    - low/medium → 预先授权范围内自动
    """
    import policy
    low = (text or '').lower()
    # 硬高风险：先于 preapproved，防止白名单误降级
    hard_high = []
    for category, words in policy.HIGH_RISK.items():
        if any(policy._match(w, low) for w in words):
            hard_high.append(category)
    if hard_high:
        return {
            'source': 'policy.HIGH_RISK',
            'tier': 'high',
            'effective': 'high',
            'categories': hard_high,
            'decision': 'pause_approval',
            'note': '硬高风险命中；单次审批，不受 preapproved 降级',
            'ai_may_downgrade': False,
        }
    raw = policy.check(text or '')
    tier = raw.get('tier') or 'medium'
    cats = list(raw.get('categories') or [])
    unknown = 'unclassified' in cats or tier not in ('low', 'medium', 'high')
    if unknown:
        decision = 'pause_approval'
        effective = 'unknown'
    elif tier == 'high':
        decision = 'pause_approval'
        effective = 'high'
    else:
        decision = 'auto'
        effective = tier
    return {
        'source': 'policy.check',
        'tier': tier,
        'effective': effective,
        'categories': cats,
        'decision': decision,
        'note': raw.get('note') or raw.get('reason') or '',
        'ai_may_downgrade': False,
    }


def pool_snapshot() -> dict:
    import ai_hub
    import threading
    discovered = {}
    hub_error = None
    try:
        import nodes
        box = {}

        def _discover():
            try:
                box['rows'] = [n for n in nodes.discover() if isinstance(n, dict) and n.get('id')]
            except Exception as exc:  # noqa: BLE001
                box['err'] = str(exc)[:160]

        th = threading.Thread(target=_discover, daemon=True)
        th.start()
        th.join(12)
        if th.is_alive():
            hub_error = 'nodes.discover_timeout_12s'
        elif box.get('err'):
            hub_error = box['err']
        else:
            discovered = {n['id']: n for n in box.get('rows') or []}
    except Exception as exc:  # noqa: BLE001 — hub 暂不可达时不阻塞整池
        hub_error = str(exc)[:160]
    # fabric 补全（含 debian）；hub 失败时仍可用
    fabric_path = AOS / 'nodes' / 'NODE-FABRIC.json'
    if fabric_path.is_file():
        try:
            fabric = json.loads(fabric_path.read_text(encoding='utf-8'))
            for n in fabric.get('nodes') or []:
                nid = n.get('id')
                if not nid:
                    continue
                if nid not in discovered:
                    discovered[nid] = {
                        'id': nid,
                        'online': bool(n.get('reachable') or n.get('online')),
                        'family': 'linux' if 'debian' in str(nid) else n.get('os'),
                    }
                elif n.get('reachable') and not discovered[nid].get('online'):
                    discovered[nid]['online'] = True
        except (OSError, ValueError):
            pass
    # 本机始终视为 online
    discovered.setdefault('mac', {'id': 'mac', 'online': True, 'family': 'darwin'})
    discovered['mac']['online'] = True
    node_rows = []
    for nid in POOL_NODES:
        row = discovered.get(nid) or {'id': nid, 'online': False}
        node_rows.append({
            'id': nid,
            'online': bool(row.get('online')),
            'family': row.get('family'),
            'platform': row.get('platform'),
        })
    ais = []
    for aid in DYNAMIC_AIS:
        ad = ai_hub.ADAPTERS_BY_ID.get(aid)
        if not ad:
            ais.append({'id': aid, 'connected': False})
            continue
        try:
            connected = bool(ad.automatic_ready())
        except Exception:  # noqa: BLE001
            connected = False
        ais.append({
            'id': aid,
            'connected': connected,
            'call_mode': ad.call_mode,
            'priority': ad.priority,
        })
    claude = ai_hub.ADAPTERS_BY_ID.get('claude')
    if claude:
        try:
            c_ok = bool(claude.automatic_ready())
        except Exception:  # noqa: BLE001
            c_ok = False
        ais.append({
            'id': 'claude',
            'connected': c_ok,
            'call_mode': claude.call_mode,
            'priority': claude.priority,
            'role': 'fallback_only',
        })
    out = {'nodes': node_rows, 'ais': ais, 'at': now()}
    if hub_error:
        out['hub_error'] = hub_error
    return out


def pick_ai(preferred: str | None, usable: list[str], learning: dict,
            task_type: str | None = None, collaboration: str = 'single',
            objective: str = '') -> dict:
    """E2：按任务类型能力画像匹配；成功率+探索；会话数受 gate 约束。"""
    import ai_hub
    import random
    import resources
    import aos_ai_profiles

    gate = resources.gate()
    ttype = task_type or aos_ai_profiles.classify_task(objective)
    match = aos_ai_profiles.match_ais(ttype, list(usable or DYNAMIC_AIS), gate=gate,
                                      collaboration=collaboration)
    chain = []
    if preferred:
        chain.append(preferred)
    for aid in match.get('chosen') or []:
        if aid not in chain:
            chain.append(aid)
    for row in match.get('ranked') or []:
        aid = row.get('aid')
        if aid and aid not in chain:
            chain.append(aid)
    for aid in DYNAMIC_AIS:
        if aid not in chain:
            chain.append(aid)
    for aid in list(chain):
        nxt = ai_hub.FALLBACK_CHAIN.get(aid)
        if nxt and nxt not in chain:
            chain.append(nxt)

    import aos_experience
    exp_pol = aos_experience.load_policy()
    min_n = int(exp_pol.get('min_samples_before_penalize') or 5)
    under = [r['aid'] for r in (match.get('ranked') or []) if r.get('samples', 0) < min_n]
    explore = bool(under) and aos_experience.should_explore('ai') and match.get('budget', 0) > 0
    if explore:
        for aid in under:
            if aid in chain:
                chain.remove(aid)
                chain.insert(0, aid)

    chosen = None
    for aid in chain:
        ad = ai_hub.ADAPTERS_BY_ID.get(aid)
        if ad and ad.automatic_ready() and ad.call_mode == 'automatic':
            chosen = aid
            break
    return {
        'chosen': chosen,
        'chain': chain,
        'usable': usable,
        'explore': explore,
        'under_sampled': under,
        'task_type': ttype,
        'match': match,
        'session_budget': match.get('budget'),
        'collaboration': collaboration,
    }


def pick_node(preferred: list[str] | None, pool: dict, learning: dict,
              task_type: str | None = None, objective: str = '',
              intent: str | None = None, pipeline: bool = False) -> dict:
    """E3：按节点能力画像匹配；只选已在线节点，不强制启 VM。"""
    import aos_node_profiles
    import resources
    gate = resources.gate()
    nodes_list = list(pool.get('nodes') or [])
    # 补齐离线节点档案占位（不标记 online）
    have = {n.get('id') for n in nodes_list}
    for nid in POOL_NODES:
        if nid not in have:
            nodes_list.append({'id': nid, 'online': False})
    ttype = task_type or aos_node_profiles.classify_node_task(objective, intent)
    match = aos_node_profiles.match_nodes(
        ttype, nodes_list, preferred=preferred, gate=gate, pipeline=pipeline)
    online = sorted(n['id'] for n in nodes_list if n.get('online'))
    chosen = match.get('primary') or ('mac' if 'mac' in online else (online[0] if online else 'mac'))
    # 兼容旧 ranked 形状 [(rate, nid), ...]
    legacy = [(r.get('score', 0), r.get('node')) for r in (match.get('ranked') or [])]
    return {
        'chosen': chosen,
        'online': online,
        'ranked': legacy,
        'task_type': ttype,
        'match': match,
        'pipeline': match.get('pipeline') or [],
        'allow_vm_start': gate.get('allow_vm_start'),
    }


def goal_path(goal_id: str) -> Path:
    if not re.fullmatch(r'[a-f0-9]{32}', goal_id or ''):
        raise ValueError('goal id 无效')
    return GOALS / (goal_id + '.json')


def save_goal(doc: dict) -> Path:
    return _write_json(goal_path(doc['id']), doc)


def load_goal(goal_id: str) -> dict:
    path = goal_path(goal_id)
    if not path.is_file():
        raise ValueError('目标不存在：' + goal_id)
    return json.loads(path.read_text(encoding='utf-8'))


def build_plan_tree(objective: str, domains: list[str], steps: list[dict]) -> dict:
    """E1 最小规划树：战略→项目→阶段→任务→子任务→步骤→验收证据（规则生成，可扩展）。"""
    strategy = {
        'id': 'strategy',
        'title': '完成用户目标并留下可验证证据',
        'objective': objective,
    }
    project = {
        'id': 'project',
        'title': 'domains:' + ','.join(domains or ['general']),
        'domains': domains,
        'project_id': None,  # E6 预留
    }
    phases = []
    # 按域分阶段；general 单阶段
    phase_domains = domains if domains else ['general']
    for i, d in enumerate(phase_domains):
        phase_steps = [s for s in steps if d in (s.get('domains') or domains or [])]
        if not phase_steps and i == 0:
            phase_steps = list(steps)
        tasks = []
        for s in phase_steps:
            tasks.append({
                'id': 'task:' + str(s.get('key') or uuid.uuid4().hex[:8]),
                'title': s.get('intent') or s.get('key') or 'step',
                'depends_on': [],
                'parallel_ok': s.get('intent') in ('diagnose', 'netcheck', 'logcheck', 'test'),
                'risk_boundary': s.get('risk'),
                'subtasks': [{
                    'id': 'sub:' + str(s.get('key')),
                    'steps': [s.get('key')],
                    'evidence': ['step_result', 'receipt'],
                }],
                'node': s.get('node'),
                'ai': s.get('ai'),
            })
        phases.append({
            'id': 'phase:%s' % d,
            'title': '阶段 · %s' % d,
            'domain': d,
            'tasks': tasks,
        })
    return {
        'schema': 'veltrix.aos.plan_tree/v1',
        'strategy': strategy,
        'project': project,
        'phases': phases,
        'schedule': None,  # 周期目标预留
        'trigger': None,   # 条件触发预留
        'critical_path': [t['id'] for p in phases for t in p.get('tasks') or [] if not t.get('parallel_ok')],
        'parallel_edges': [t['id'] for p in phases for t in p.get('tasks') or [] if t.get('parallel_ok')],
    }


def replan_remaining(doc: dict) -> dict:
    """环境变化时重规划剩余步骤：离线节点换路、门禁 warn 跳过非紧急、记证据。"""
    import resources
    gate = resources.gate()
    pool = pool_snapshot()
    online = {n['id'] for n in pool.get('nodes') or [] if n.get('online')}
    done = set((doc.get('checkpoint') or {}).get('done') or [])
    changes = []
    for step in doc.get('steps') or []:
        if step.get('key') in done or step.get('status') in ('completed', 'skipped_domain_pack', 'skipped_replan'):
            continue
        node = step.get('node')
        if node and node not in online and node != 'mac':
            # 优先 mac / 仍在线的 preferred
            pick = pick_node(step.get('preferred_systems') or ['mac'], pool, load_learning())
            if pick.get('chosen') != node:
                changes.append({'step': step.get('key'), 'from': node, 'to': pick['chosen'], 'reason': 'node_offline'})
                step['node'] = pick['chosen']
                step['replan'] = changes[-1]
        if gate.get('pause_non_urgent') and step.get('intent') in ('archive',) and not step.get('requires_approval'):
            step['status'] = 'skipped_replan'
            step['replan'] = {'reason': 'gate_pause_non_urgent', 'level': (gate.get('state') or {}).get('level')}
            changes.append({'step': step.get('key'), 'skipped': True, 'reason': 'gate_pause_non_urgent'})
            done_list = list((doc.get('checkpoint') or {}).get('done') or [])
            if step.get('key') not in done_list:
                done_list.append(step.get('key'))
                doc.setdefault('checkpoint', {})['done'] = done_list
    doc['replan_log'] = list(doc.get('replan_log') or []) + [{'at': now(), 'changes': changes, 'gate': {
        'level': (gate.get('state') or {}).get('level'),
        'allow_vm_start': gate.get('allow_vm_start'),
        'pause_non_urgent': gate.get('pause_non_urgent'),
    }}]
    doc['pool'] = pool
    return {'changes': changes, 'count': len(changes)}


def attach_grok_handoff(doc: dict) -> dict | None:
    """可选：为大目标生成 Grok handoff 包（不自动读回；Ch27#2 仍为 cancelled）。"""
    obj = doc.get('objective') or ''
    if len(obj) < 80 and '拆解' not in obj and 'handoff' not in obj.lower():
        return None
    try:
        import ai_hub
        grok = ai_hub.ADAPTERS_BY_ID.get('grok')
        if not grok:
            return {'ok': False, 'error': 'grok_adapter_missing', 'mode': 'handoff_only'}
        task = {'id': doc.get('id'), 'objective': obj, 'files': [], 'status': 'pending',
                'plan_tree': doc.get('plan_tree')}
        out = grok.handoff(task)
        return {
            'ok': True,
            'mode': 'handoff_only',
            'note': 'Grok 不自动读回；规划主路径仍为 Goal Engine。Ch27#2=cancelled',
            'output_preview': (out.get('output') or '')[:400],
            'path': out.get('path') or out.get('handoff_path'),
        }
    except Exception as exc:  # noqa: BLE001
        return {'ok': False, 'error': str(exc)[:200], 'mode': 'handoff_only'}


def create_approval_ticket(goal: dict, step_keys: list[str]) -> dict:
    """高风险单次审批票：绑定具体步骤/资源/影响，用后即废，不作永久授权。

    同时写入统一审批仓（AP-）供 Telegram 按钮/自由语言使用；保留 legacy 文件兼容旧路径。
    """
    import aos_approval
    steps = [s for s in goal.get('steps') or [] if s.get('key') in step_keys]
    risk = goal.get('risk') or {}
    risk_label = risk.get('effective') or risk.get('tier') or risk.get('note') or 'high'
    domains = goal.get('domains') or []
    ops = [
        {
            'key': s.get('key'),
            'intent': s.get('intent'),
            'objective': s.get('objective') or goal.get('objective'),
            'node': s.get('node'),
            'ai': s.get('ai'),
        }
        for s in steps
    ]
    operation = '；'.join(
        f"{o.get('intent') or o.get('key')}@{o.get('node') or 'mac'}" for o in ops
    ) or (goal.get('objective') or 'goal-steps')
    reason = (
        risk.get('note')
        or f"Goal 风险决策={risk.get('decision') or 'pause_approval'}；类别={risk.get('categories') or []}"
    )
    impact = (
        f"域={domains}；模式={(goal.get('mode') or {}).get('mode')}；"
        f"节点={sorted({s.get('node') for s in steps if s.get('node')})}；"
        f"AI={sorted({s.get('ai') for s in steps if s.get('ai')})}"
    )
    rollback = '拒绝审批即可取消目标；单次票用后即废；不改 HARD_RISK/永久授权'
    uni = aos_approval.create_ticket(
        kind='goal',
        subject_id=goal['id'],
        title=(goal.get('objective') or goal['id'])[:200],
        operation=str(operation)[:400],
        reason=str(reason)[:500],
        impact=impact,
        risk=str(risk_label),
        rollback=rollback,
        channel='prod',
        meta={'step_keys': step_keys, 'operations': ops, 'goal_risk': risk},
    )
    if not uni.get('ok'):
        # 高风险缺字段：不得执行
        goal['status'] = 'awaiting_approval'
        goal['error'] = 'missing_required_fields:' + ','.join(uni.get('missing') or [])
        save_goal(goal)
        return uni
    ticket_id = uni['id']
    # legacy mirror（goal 引擎 run_goal 仍可读）
    legacy = {
        'id': ticket_id,
        'goal_id': goal['id'],
        'created_at': now(),
        'expires_at': uni.get('expires_at'),
        'single_use': True,
        'used': False,
        'step_keys': step_keys,
        'operations': ops,
        'operation': uni.get('operation'),
        'reason': uni.get('reason'),
        'impact': uni.get('impact'),
        'risk': uni.get('risk'),
        'rollback': uni.get('rollback'),
        'resources': {
            'nodes': sorted({s.get('node') for s in steps if s.get('node')}),
            'ais': sorted({s.get('ai') for s in steps if s.get('ai')}),
        },
        'status': 'pending',
        'unified': True,
    }
    APPROVALS.mkdir(parents=True, exist_ok=True, mode=0o700)
    _write_json(APPROVALS / (ticket_id + '.json'), legacy)
    goal.setdefault('approval_tickets', []).append(ticket_id)
    goal['pending_ticket'] = ticket_id
    goal['status'] = 'awaiting_approval'
    save_goal(goal)
    return {**uni, 'operations': ops, 'goal_id': goal['id']}


def submit(objective: str, *, enqueue: bool = True, auto_run: bool = True,
           project_id: str | None = None) -> dict:
    """提交目标：建计划、核定风险、选模式、持久化；中低风险可自动执行。"""
    import cognitive
    import aos_modes
    import aos_control
    import resources
    import aos_projects

    try:
        st = aos_control.status()
        paused = bool((st.get('flow') or {}).get('paused')) or bool((st.get('vos_kernel') or {}).get('paused'))
        if paused:
            return {'ok': False, 'error': '紧急停止/暂停中；先 /resume confirm'}
    except Exception:  # noqa: BLE001
        pass

    objective = (objective or '').strip()
    if len(objective) < 2:
        return {'ok': False, 'error': '目标太短'}

    # E6：项目解析（@medcore / project:veltrix / 显式 project_id）
    resolved = aos_projects.resolve_project(objective, explicit=project_id)
    if resolved.get('source') in ('at_prefix', 'project_prefix') and resolved.get('objective'):
        objective = resolved['objective']
    project_id = resolved.get('project_id') or 'veltrix'
    proj = resolved.get('project') or aos_projects.get_project(project_id)

    domains = detect_domains(objective)
    perm = aos_projects.check_permissions(project_id, domains, objective)
    if not perm.get('ok'):
        return {'ok': False, 'error': perm.get('error'), 'project_id': project_id, 'permissions': perm}
    gate = resources.gate()
    # 席位对账：释放僵尸占用后再判定（内部并行席位 ≠ 服务商额度）
    try:
        from aos_budget_director import reconcile_stale_slots, user_block_message
        reconcile_stale_slots(max_age_hours=6.0)
    except Exception:  # noqa: BLE001
        user_block_message = None  # type: ignore
    slot = aos_projects.can_accept_goal(project_id, gate)
    if not slot.get('ok'):
        # 软降级：入等待队列 + 中文说明；不再抛裸 project_budget_exhausted
        if user_block_message:
            try:
                return user_block_message(
                    project_id=project_id, slot=slot, objective=objective)
            except Exception:  # noqa: BLE001
                pass
        return {
            'ok': False,
            'error': 'parallel_slots_full',
            'error_code': 'parallel_slots_full',
            'legacy_error': 'project_budget_exhausted',
            'limit_type': 'project_parallel_slots',
            'project_id': project_id,
            'slot': slot,
            'queued': False,
            'reply': (
                f'暂时无法立刻执行新的工程目标：项目「{project_id}」内部并发席位已满'
                f'（可用 {slot.get("slots")} · 占用 {slot.get("active")}）。'
                f'这不是 AI 服务商额度，也不是真钱花光。'
                f'查进度/查预算/审批/取消仍可用；任务可进入等待队列。'
            ),
        }

    risk = risk_engine(objective)
    # 风险锁定：后续步骤只能读，不能被 AI 改
    risk_locked = dict(risk)

    plan = cognitive.build_plan(objective)
    # 用独立引擎覆盖 cognitive 的整体风险标记（仍保留子句信息）
    plan['risk_engine'] = risk_locked
    plan['risk'] = risk_locked['effective'] if risk_locked['effective'] != 'unknown' else 'high'

    multi_node = len(domains) > 1 or 'infra' in domains
    mode = aos_modes.select_mode(
        objective,
        risk='high' if risk_locked['decision'] == 'pause_approval' else risk_locked['effective'],
        multi_node=multi_node,
        unattended=risk_locked['decision'] == 'auto',
    )
    aos_modes.save_decision(mode)

    pool = pool_snapshot()
    learning = load_learning()
    usable = [a['id'] for a in pool['ais'] if a.get('connected') and a.get('id') in DYNAMIC_AIS]
    # 联合攻坚：跨域复合目标用 pipeline；含审查词用 review
    collab = 'single'
    if len(domains) > 1:
        collab = 'pipeline'
    if re.search(r'审查|交叉|review', objective, re.I):
        collab = 'review'
    ai_pick = pick_ai(mode.get('preferred_ai'), usable, learning,
                      objective=objective, collaboration=collab)

    steps = []
    for step in plan.get('steps') or []:
        node_pick = pick_node(
            step.get('preferred_systems'), pool, learning,
            objective=(step.get('objective') or objective),
            intent=step.get('intent'),
            pipeline=len(domains) > 1,
        )
        # 逐步按 intent 再匹配一次（精细画像）
        step_pick = pick_ai(
            ai_pick.get('chosen'), usable, learning,
            objective=(step.get('objective') or objective),
            collaboration='single',
        ) if step.get('ai') else ai_pick
        step_ai = step_pick['chosen'] if step.get('ai') else None
        # 步骤风险不得低于引擎核定（禁止降级）
        step_risk = risk_locked['effective']
        needs_approval = risk_locked['decision'] == 'pause_approval'
        steps.append({
            **step,
            'ai': step_ai or step.get('ai'),
            'ai_chain': step_pick.get('chain') or ai_pick['chain'],
            'task_type': step_pick.get('task_type') or node_pick.get('task_type'),
            'node_task_type': node_pick.get('task_type'),
            'node': node_pick['chosen'],
            'node_online': node_pick['online'],
            'node_match': {'primary': node_pick.get('chosen'),
                           'pipeline': node_pick.get('pipeline'),
                           'score': (node_pick.get('match') or {}).get('ranked', [{}])[0].get('score')
                           if (node_pick.get('match') or {}).get('ranked') else None},
            'risk': step_risk,
            'requires_approval': needs_approval,
            'status': 'blocked_approval' if needs_approval else 'ready',
            'domains': domains,
        })

    plan_tree = build_plan_tree(objective, domains, steps)
    goal_id = uuid.uuid4().hex
    doc = {
        'id': goal_id,
        'schema': 'veltrix.aos.goal/v1',
        'created_at': now(),
        'updated_at': now(),
        'objective': objective,
        'domains': domains,
        'status': 'awaiting_approval' if risk_locked['decision'] == 'pause_approval' else 'ready',
        'risk': risk_locked,
        'mode': {
            'mode': mode.get('mode'),
            'mode_name': mode.get('mode_name'),
            'preferred_ai': mode.get('preferred_ai'),
            'decision_id': mode.get('id'),
            'reasons': mode.get('reasons'),
        },
        'pool': pool,
        'ai_selection': ai_pick,
        'ai_task_type': ai_pick.get('task_type'),
        'ai_collaboration': collab,
        'cognitive_plan_id': plan.get('id'),
        'plan_tree': plan_tree,
        'schedule': None,
        'trigger': None,
        'project_id': project_id,
        'project': {
            'id': project_id,
            'name': (proj or {}).get('name'),
            'priority': (proj or {}).get('priority'),
            'source': resolved.get('source'),
            'memory_ns': (proj or {}).get('memory_ns'),
        },
        'steps': steps,
        'results': [],
        'approval_tickets': [],
        'pending_ticket': None,
        'checkpoint': {'done': [], 'cursor': 0},
        'replan_log': [],
    }
    handoff = attach_grok_handoff(doc)
    if handoff:
        doc['grok_handoff'] = handoff
    # persist cognitive plan too
    cognitive.save_plan(plan)
    save_goal(doc)
    try:
        aos_projects.register_goal(project_id, goal_id, objective, state='running')
    except Exception:  # noqa: BLE001
        pass

    gate = resources.gate()
    if not gate.get('allow_new_tasks', True) and risk_locked['decision'] == 'auto':
        doc['status'] = 'paused_resource'
        doc['error'] = 'resources.gate 禁止新任务'
        save_goal(doc)
        return {'ok': False, 'goal': doc, 'error': doc['error']}
    # warn：仍允 auto 轻量，但跳过 flow 强 enqueue 减负
    if gate.get('pause_non_urgent') and enqueue:
        enqueue = False
        doc['enqueue_skipped'] = 'gate_pause_non_urgent'
        save_goal(doc)

    flow_info = None
    if enqueue:
        flow_info = aos_modes.enqueue_flow(objective, mode, priority=5)
        doc['flow'] = flow_info
        save_goal(doc)

    if risk_locked['decision'] == 'pause_approval':
        ticket = create_approval_ticket(doc, [s['key'] for s in steps])
        doc = load_goal(goal_id)
        if not ticket.get('ok'):
            return {
                'ok': False,
                'goal_id': goal_id,
                'status': doc.get('status'),
                'approval_required': True,
                'error': ticket.get('error') or 'missing_required_fields',
                'missing': ticket.get('missing'),
                'note': '缺少必要信息的高风险任务不得执行',
            }
        return {
            'ok': True,
            'goal_id': goal_id,
            'status': doc['status'],
            'risk': risk_locked,
            'approval_required': True,
            'ticket_id': ticket['id'],
            'operation': ticket.get('operation'),
            'reason': ticket.get('reason'),
            'impact': ticket.get('impact'),
            'rollback': ticket.get('rollback'),
            'telegram_hint': '点消息按钮批准，或说「批准」/「批准 %s」' % ticket['id'],
            'operations': ticket.get('operations'),
        }

    if auto_run:
        return run_goal(goal_id)
    return {'ok': True, 'goal_id': goal_id, 'status': doc['status'], 'risk': risk_locked}


def _shell_cmd_for(node: str, intent: str) -> str:
    """按节点家族选择只读探测命令，避免把 Linux 命令派到 Windows。"""
    if node == 'windows':
        return (
            'Write-Output \"WIN_DIAG\"; '
            '$os=Get-CimInstance Win32_OperatingSystem; '
            'Write-Output ($os.Caption+\" \"+$os.OSArchitecture); '
            'Write-Output (\"FreeGB=\"+[math]::Round($os.FreePhysicalMemory/1MB,1)); '
            'Get-Date -Format o'
        )
    if intent == 'netcheck':
        return 'uname -sm; (command -v ss >/dev/null && ss -tln | head -10) || netstat -an 2>/dev/null | head -10; date -u +%Y-%m-%dT%H:%M:%SZ'
    if intent == 'logcheck':
        return 'uname -sm; (journalctl -n 10 --no-pager 2>/dev/null || log show --last 5m 2>/dev/null || dmesg 2>/dev/null) | tail -20'
    # diagnose / default — portable
    return (
        'uname -sm; '
        '(command -v free >/dev/null && free -m | head -2) || '
        '(sysctl -n hw.memsize 2>/dev/null | awk \'{printf \"mem_bytes %s\\n\",$1}\') || true; '
        'df -h / 2>/dev/null | tail -1; '
        'date -u +%Y-%m-%dT%H:%M:%SZ'
    )


def _exec_shell_step(step: dict) -> dict:
    import nodes
    import aos_node_profiles
    node = step.get('node') or 'mac'
    cmd = _shell_cmd_for(node, step.get('intent') or 'diagnose')
    ntype = step.get('node_task_type') or aos_node_profiles.classify_node_task(
        step.get('objective') or '', step.get('intent'))
    primary_cap = 'network' if ntype in ('ops', 'light') else (
        'build_speed' if ntype == 'build' else (
            'test_speed' if ntype == 'test' else 'success_rate'))

    def _run_on(target: str) -> dict:
        t0 = time.time()
        if target == 'debian':
            try:
                online_ids = {n['id'] for n in nodes.discover() if n.get('online')}
            except Exception:  # noqa: BLE001
                online_ids = set()
            if 'debian' not in online_ids:
                import subprocess
                proc = subprocess.run(
                    ['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', 'debian-fixed', cmd],
                    capture_output=True, text=True, timeout=60)
                lat = (time.time() - t0) * 1000
                ok = proc.returncode == 0
                aos_node_profiles.record_capability('debian', primary_cap, ok, latency_ms=lat)
                aos_node_profiles.record_capability('debian', 'network', ok, latency_ms=lat)
                return {
                    'ok': ok, 'node': 'debian-fixed', 'exit_code': proc.returncode,
                    'output': (proc.stdout or '')[:2000],
                    'error': (proc.stderr or '')[:400] if proc.returncode else None,
                    'latency_ms': round(lat, 1), 'node_task_type': ntype,
                }
        try:
            result = nodes.exec_command(target, cmd, timeout=90)
            lat = (time.time() - t0) * 1000
            ok = result.get('status') == 'completed' and result.get('exit_code', 1) == 0
            aos_node_profiles.record_capability(target, primary_cap, ok, latency_ms=lat)
            aos_node_profiles.record_capability(target, 'network', ok, latency_ms=lat)
            out = {
                'ok': ok, 'node': target, 'exit_code': result.get('exit_code'),
                'output': (result.get('output') or '')[:2000],
                'error': result.get('error'), 'task_id': result.get('task_id'),
                'latency_ms': round(lat, 1), 'node_task_type': ntype,
            }
            # 产物回传：若输出含 ARTIFACT_PATH=... 则复制
            m = re.search(r'ARTIFACT_PATH=(\S+)', out.get('output') or '')
            if ok and m and target == 'mac':
                art = aos_node_profiles.return_artifact(target, Path(m.group(1)), label='shell')
                out['artifact'] = art
            return out
        except Exception as exc:  # noqa: BLE001
            aos_node_profiles.record_capability(target, primary_cap, False)
            return {'ok': False, 'node': target, 'error': str(exc)[:300], 'node_task_type': ntype}

    first = _run_on(node)
    if first.get('ok'):
        return first
    # E3 故障降级：换在线节点重试一次（不启 VM）
    try:
        pool = pool_snapshot()
        mig = aos_node_profiles.migrate_on_failure(
            node, ntype, pool.get('nodes') or [],
            preferred=step.get('preferred_systems'))
        alt = mig.get('to')
        if alt and alt != node:
            second = _run_on(alt)
            second['migrated_from'] = node
            second['migrate'] = {'from': node, 'to': alt}
            return second
    except Exception as exc:  # noqa: BLE001
        first['migrate_error'] = str(exc)[:120]
    return first


def _exec_ai_step(step: dict, objective: str) -> dict:
    """动态调用已验证自动 AI；失败按 chain 接力，不无限重试；写入 E2 能力画像。"""
    import ai_hub
    import aos_ai_profiles
    chain = [a for a in (step.get('ai_chain') or []) if a in list(DYNAMIC_AIS) + ['claude']]
    if step.get('ai') and step['ai'] not in chain:
        chain.insert(0, step['ai'])
    task_type = step.get('task_type') or aos_ai_profiles.classify_task(objective, step.get('intent'))
    # 主能力：该任务类型权重最高的维度
    weights = aos_ai_profiles.TASK_TYPE_WEIGHTS.get(task_type) or {}
    primary_cap = max(weights, key=weights.get) if weights else 'success_rate'
    errors = []
    for aid in chain[:4]:
        ad = ai_hub.ADAPTERS_BY_ID.get(aid)
        if not ad or not ad.automatic_ready() or ad.call_mode != 'automatic':
            errors.append('%s:not_ready' % aid)
            continue
        try:
            prompt = '用不超过80字完成只读任务并给出结论：' + (step.get('objective') or objective)
            t0 = time.time()
            task = ai_hub.new_adapter_task(aid, prompt, [], mode='read-only', timeout=90)
            result = ai_hub.run_adapter_task(task)
            latency = (time.time() - t0) * 1000
            ok = bool(result.get('ok') or result.get('status') in ('completed', 'ok', True))
            record_outcome('ai', aid, ok)
            aos_ai_profiles.record_capability(aid, primary_cap, ok, latency_ms=latency)
            # speed：延迟越低越好 → 记录为 ok if latency<60s
            aos_ai_profiles.record_capability(aid, 'speed', ok and latency < 60000, latency_ms=latency)
            if ok:
                return {'ok': True, 'ai': aid, 'task_type': task_type, 'capability': primary_cap,
                        'latency_ms': round(latency, 1),
                        'result': {
                    k: result.get(k) for k in ('status', 'ok', 'output', 'summary', 'error') if k in result
                }}
            errors.append('%s:%s' % (aid, str(result.get('error') or result.get('status'))[:80]))
            aos_ai_profiles.record_capability(aid, 'recovery', False, latency_ms=latency)
        except Exception as exc:  # noqa: BLE001
            errors.append('%s:%s' % (aid, str(exc)[:80]))
            record_outcome('ai', aid, False)
            aos_ai_profiles.record_capability(aid, primary_cap, False)
            continue
    return {'ok': False, 'error': 'ai_chain_exhausted', 'errors': errors[:6], 'task_type': task_type}


def run_goal(goal_id: str, *, approved_ticket: str | None = None) -> dict:
    import aos_control
    import aos_circuit

    try:
        st = aos_control.status()
        paused = bool((st.get('flow') or {}).get('paused')) or bool((st.get('vos_kernel') or {}).get('paused'))
        if paused:
            return {'ok': False, 'error': '紧急停止/暂停中'}
    except Exception:  # noqa: BLE001
        pass

    doc = load_goal(goal_id)
    if doc.get('status') == 'completed':
        return {'ok': True, 'goal_id': goal_id, 'status': 'completed', 'note': '已完成'}

    # circuit
    try:
        if hasattr(aos_circuit, 'allow') and not aos_circuit.allow('goal-engine'):
            doc['status'] = 'circuit_open'
            save_goal(doc)
            return {'ok': False, 'error': '熔断开启', 'goal_id': goal_id}
    except Exception:  # noqa: BLE001
        pass

    # approval gate
    if any(s.get('requires_approval') and s.get('status') != 'approved' for s in doc.get('steps') or []):
        if not approved_ticket:
            return {
                'ok': False,
                'goal_id': goal_id,
                'status': 'awaiting_approval',
                'pending_ticket': doc.get('pending_ticket'),
                'error': '需要单次审批票',
            }
        tpath = APPROVALS / (approved_ticket + '.json')
        # allow prefix match for short telegram ids
        if not tpath.is_file():
            matches = list(APPROVALS.glob(approved_ticket + '*.json'))
            if len(matches) == 1:
                tpath = matches[0]
            else:
                return {'ok': False, 'error': '审批票不存在'}
        ticket = json.loads(tpath.read_text(encoding='utf-8'))
        if ticket.get('used') or ticket.get('status') == 'used':
            return {'ok': False, 'error': '审批票已使用（非永久授权）'}
        if ticket.get('goal_id') != goal_id:
            return {'ok': False, 'error': '审批票与目标不匹配'}
        exp = ticket.get('expires_at')
        if exp and exp < now():
            return {'ok': False, 'error': '审批票已过期'}
        allowed = set(ticket.get('step_keys') or [])
        for step in doc['steps']:
            if step.get('key') in allowed:
                step['status'] = 'approved'
                step['requires_approval'] = False
        ticket['used'] = True
        ticket['status'] = 'used'
        ticket['used_at'] = now()
        _write_json(tpath, ticket)
        doc['pending_ticket'] = None
        doc['status'] = 'running'
        save_goal(doc)

    doc['status'] = 'running'
    save_goal(doc)
    # E1：执行前按当前环境重规划剩余步骤
    try:
        replan_remaining(doc)
        save_goal(doc)
    except Exception as exc:  # noqa: BLE001
        doc.setdefault('replan_log', []).append({'at': now(), 'error': str(exc)[:160]})
        save_goal(doc)
    results = list(doc.get('results') or [])
    checkpoint = doc.get('checkpoint') or {'done': [], 'cursor': 0}

    # 领域工具包（G1/G2/G3）：与步骤引擎共用，不另建系统；单域故障只记录
    domains = doc.get('domains') or []
    if any(d in domains for d in ('infra', 'medcore', 'dev')) and 'domain_pack' not in (checkpoint.get('done') or []):
        try:
            import aos_goal_tools
            pack = aos_goal_tools.run_domain_pack(domains)
        except Exception as exc:  # noqa: BLE001
            pack = {'ok': False, 'error': str(exc)[:200]}
        results.append({'step': 'domain_pack', 'at': now(), 'out': pack})
        checkpoint['done'] = list(checkpoint.get('done') or []) + ['domain_pack']
        doc['results'] = results
        doc['checkpoint'] = checkpoint
        doc['domain_pack'] = pack
        doc['updated_at'] = now()
        save_goal(doc)
        record_outcome('modes', 'domain_pack', bool(pack.get('ok')))
        # 领域包已覆盖时：跳过全部 AI 步骤，避免额度/超时空转；保留无 AI 的 shell 步作补充证据
        if pack.get('ok'):
            for step in doc.get('steps') or []:
                if step.get('ai'):
                    step['status'] = 'skipped_domain_pack'
                    checkpoint['done'] = list(checkpoint.get('done') or []) + [step.get('key')]
            doc['checkpoint'] = checkpoint
            save_goal(doc)

    for index, step in enumerate(doc.get('steps') or []):
        if step.get('key') in checkpoint.get('done', []):
            continue
        if step.get('requires_approval') and step.get('status') != 'approved':
            doc['status'] = 'awaiting_approval'
            save_goal(doc)
            break
        intent = step.get('intent')
        # 学习加权：同意图优先成功率更高的在线节点
        if step.get('preferred_systems'):
            node_pick = pick_node(step.get('preferred_systems'), doc.get('pool') or pool_snapshot(), load_learning())
            step['node'] = node_pick['chosen']
        if intent in ('diagnose', 'netcheck', 'logcheck', 'archive', 'test') and not step.get('ai'):
            out = _exec_shell_step(step)
        elif intent in ('diagnose', 'netcheck', 'logcheck') or (
            intent in ('analyze', 'test') and not step.get('files')
        ):
            # prefer shell for ops-like; AI for analyze
            if intent in ('diagnose', 'netcheck', 'logcheck'):
                out = _exec_shell_step(step)
            else:
                out = _exec_ai_step(step, doc['objective'])
        elif step.get('ai'):
            out = _exec_ai_step(step, doc['objective'])
        else:
            out = _exec_shell_step(step)

        step['status'] = 'completed' if out.get('ok') else 'failed'
        step['finished_at'] = now()
        results.append({'step': step.get('key'), 'at': now(), 'out': out})
        record_outcome('nodes', step.get('node') or 'mac', bool(out.get('ok')))
        if step.get('ai'):
            record_outcome('ai', step.get('ai'), bool(out.get('ok')))
        mode_id = (doc.get('mode') or {}).get('mode')
        if mode_id:
            record_outcome('modes', mode_id, bool(out.get('ok')))
        checkpoint['done'] = list(checkpoint.get('done') or []) + [step.get('key')]
        checkpoint['cursor'] = index + 1
        doc['results'] = results
        doc['checkpoint'] = checkpoint
        doc['updated_at'] = now()
        save_goal(doc)
        if not out.get('ok'):
            # 不无限重试：标记失败，留给 relay/人工
            doc['status'] = 'failed'
            doc['error'] = 'step_failed:' + str(step.get('key'))
            save_goal(doc)
            _receipt(doc)
            exp = _learn_from_goal(doc)
            return {'ok': False, 'goal_id': goal_id, 'status': 'failed', 'step': step.get('key'),
                    'out': out, 'experience': exp}

    if doc.get('status') == 'awaiting_approval':
        _receipt(doc)
        return {'ok': True, 'goal_id': goal_id, 'status': 'awaiting_approval', 'pending_ticket': doc.get('pending_ticket')}

    doc['status'] = 'completed'
    doc['updated_at'] = now()
    save_goal(doc)
    _receipt(doc)
    exp = _learn_from_goal(doc)
    # shared memory
    try:
        import memory
        memory.add(
            'progress',
            'goal %s → %s domains=%s' % (goal_id[:8], doc['status'], ','.join(doc.get('domains') or [])),
            project='veltrix-aos',
            source='system',
        )
    except Exception:  # noqa: BLE001
        pass
    return {'ok': True, 'goal_id': goal_id, 'status': 'completed', 'results': results, 'experience': exp}


def _learn_from_goal(doc: dict) -> dict | None:
    """E4：真实证据写入经验库；E6：回写项目统计。失败不影响主流程。"""
    try:
        import aos_experience
        learned = aos_experience.analyze_goal(doc)
        doc['experience'] = learned
        save_goal(doc)
    except Exception as exc:  # noqa: BLE001
        learned = {'ok': False, 'error': str(exc)[:160]}
    try:
        import aos_projects
        pid = doc.get('project_id') or 'veltrix'
        aos_projects.finish_goal(pid, doc.get('id'), ok=(doc.get('status') == 'completed'))
    except Exception:  # noqa: BLE001
        pass
    # GENESIS：完成目标后自动投递回执摘要（失败不阻断）
    if doc.get('status') == 'completed':
        try:
            from aos_omniverse_deliver import deliver_result
            from pathlib import Path as _P
            rid = doc.get('id') or 'goal'
            receipt = _P.home() / 'Veltrix-Workspace' / 'aos' / 'receipts' / 'goals'
            # 优先已有 goal receipt；否则写短摘要
            cand = None
            for folder in (
                _P.home() / 'Veltrix-Workspace' / 'aos' / 'goals',
                receipt,
            ):
                p = folder / f'{rid}.json'
                if p.is_file():
                    cand = p
                    break
            text = (
                f"目标完成：{(doc.get('objective') or '')[:200]}\n"
                f"id={rid[:12]} domains={','.join(doc.get('domains') or [])}"
            )
            deliver_result(
                path=cand, text=None if cand else text,
                title='Goal 完成回传',
                caption=f"Goal {(doc.get('objective') or '')[:80]}",
            )
        except Exception:  # noqa: BLE001
            pass
        try:
            from aos_experience import promote_skills
            promote_skills()
        except Exception:  # noqa: BLE001
            pass
    return learned


def approve(ticket_id: str, note: str = '') -> dict:
    """消费单次审批票并继续执行绑定步骤（统一仓优先）。"""
    import aos_approval
    import policy
    # 无票号：自由语言唯一待办
    if not (ticket_id or '').strip():
        nl = aos_approval.handle_nl('批准', actor='goal_approve', channel='prod')
        return nl or {'ok': False, 'error': '缺少 ticket'}
    loaded = aos_approval.load_ticket(ticket_id)
    if not loaded.get('ok'):
        # legacy fallback
        matches = list(APPROVALS.glob(ticket_id + '*.json')) if len(ticket_id) < 40 else []
        path = APPROVALS / (ticket_id + '.json')
        if not path.is_file() and len(matches) == 1:
            path = matches[0]
            ticket_id = path.stem
        if not path.is_file():
            return {'ok': False, 'error': '审批票不存在'}
        ticket = json.loads(path.read_text(encoding='utf-8'))
        policy.approve(ticket.get('goal_id'), note=note or 'telegram scoped approve')
        return run_goal(ticket['goal_id'], approved_ticket=ticket_id)
    # 统一票：消费后把步骤标为 approved，再 run_goal（避免「票已使用」二次门禁）
    r = aos_approval.approve(loaded['id'], actor='goal_approve', note=note or 'telegram scoped approve')
    if not r.get('ok'):
        return r
    goal_id = loaded.get('subject_id') or (r.get('ticket') or {}).get('subject_id')
    if loaded.get('kind') == 'goal' and goal_id:
        policy.approve(goal_id, note=note or 'telegram scoped approve')
        lpath = APPROVALS / (loaded['id'] + '.json')
        step_keys = []
        if lpath.is_file():
            leg = json.loads(lpath.read_text(encoding='utf-8'))
            step_keys = list(leg.get('step_keys') or [])
            leg['used'] = True
            leg['status'] = 'used'
            leg['used_at'] = now()
            leg['decision'] = 'approved'
            _write_json(lpath, leg)
        meta = (loaded.get('meta') or {})
        step_keys = step_keys or list(meta.get('step_keys') or [])
        doc = load_goal(goal_id)
        allowed = set(step_keys)
        for step in doc.get('steps') or []:
            if not allowed or step.get('key') in allowed:
                step['status'] = 'approved'
                step['requires_approval'] = False
        doc['pending_ticket'] = None
        doc['status'] = 'running'
        save_goal(doc)
        return run_goal(goal_id)
    return r


def reject(ticket_id: str, note: str = '') -> dict:
    import aos_approval
    if not (ticket_id or '').strip():
        nl = aos_approval.handle_nl('拒绝', actor='goal_reject', channel='prod')
        return nl or {'ok': False, 'error': '缺少 ticket'}
    r = aos_approval.reject(ticket_id, actor='goal_reject', note=note)
    if r.get('ok'):
        return r
    # legacy fallback
    matches = list(APPROVALS.glob(ticket_id + '*.json')) if len(ticket_id) < 40 else []
    path = APPROVALS / (ticket_id + '.json')
    if not path.is_file() and len(matches) == 1:
        path = matches[0]
    if not path.is_file():
        return {'ok': False, 'error': '审批票不存在'}
    ticket = json.loads(path.read_text(encoding='utf-8'))
    ticket['status'] = 'rejected'
    ticket['used'] = True
    ticket['note'] = note
    ticket['rejected_at'] = now()
    _write_json(path, ticket)
    goal = load_goal(ticket['goal_id'])
    goal['status'] = 'cancelled'
    goal['pending_ticket'] = None
    goal['updated_at'] = now()
    save_goal(goal)
    try:
        import aos_projects
        aos_projects.finish_goal(
            goal.get('project_id') or 'veltrix', goal.get('id'), ok=False)
    except Exception:  # noqa: BLE001
        pass
    return {'ok': True, 'goal_id': goal['id'], 'status': 'cancelled'}


def _receipt(doc: dict) -> Path:
    RECEIPTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = RECEIPTS / (doc['id'] + '.json')
    slim = {
        'id': doc['id'],
        'at': now(),
        'objective': doc.get('objective'),
        'domains': doc.get('domains'),
        'status': doc.get('status'),
        'risk': doc.get('risk'),
        'mode': doc.get('mode'),
        'ai_selection': doc.get('ai_selection'),
        'plan_tree': doc.get('plan_tree'),
        'replan_log': doc.get('replan_log'),
        'grok_handoff': doc.get('grok_handoff'),
        'checkpoint': doc.get('checkpoint'),
        'results': doc.get('results'),
    }
    return _write_json(path, slim)


def status(goal_id: str | None = None) -> dict:
    if goal_id:
        return load_goal(goal_id)
    latest = sorted(GOALS.glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)
    latest = [p for p in latest if p.name != 'learning.json']
    return {
        'goals_dir': str(GOALS),
        'count': len(latest),
        'latest': [p.stem for p in latest[:10]],
        'learning': load_learning(),
        'pool': pool_snapshot(),
    }


def main(argv=None):
    p = argparse.ArgumentParser(description='VELTRIX AOS Goal Engine')
    sub = p.add_subparsers(dest='action', required=True)
    s = sub.add_parser('submit')
    s.add_argument('--objective', required=True)
    s.add_argument('--project', default=None, help='项目 id：medcore|veltrix|…')
    s.add_argument('--no-auto', action='store_true')
    s.add_argument('--no-enqueue', action='store_true')
    r = sub.add_parser('run')
    r.add_argument('--id', required=True)
    r.add_argument('--ticket')
    a = sub.add_parser('approve')
    a.add_argument('--ticket', required=True)
    a.add_argument('--note', default='')
    j = sub.add_parser('reject')
    j.add_argument('--ticket', required=True)
    j.add_argument('--note', default='')
    st = sub.add_parser('status')
    st.add_argument('--id')
    sub.add_parser('pool')
    args = p.parse_args(argv)

    if args.action == 'submit':
        print(json.dumps(submit(args.objective, enqueue=not args.no_enqueue, auto_run=not args.no_auto,
                                project_id=args.project),
                         ensure_ascii=False, indent=2))
        return 0
    if args.action == 'run':
        print(json.dumps(run_goal(args.id, approved_ticket=args.ticket), ensure_ascii=False, indent=2))
        return 0
    if args.action == 'approve':
        print(json.dumps(approve(args.ticket, args.note), ensure_ascii=False, indent=2))
        return 0
    if args.action == 'reject':
        print(json.dumps(reject(args.ticket, args.note), ensure_ascii=False, indent=2))
        return 0
    if args.action == 'status':
        print(json.dumps(status(args.id), ensure_ascii=False, indent=2))
        return 0
    if args.action == 'pool':
        print(json.dumps(pool_snapshot(), ensure_ascii=False, indent=2))
        return 0
    return 1


if __name__ == '__main__':
    raise SystemExit(main())
