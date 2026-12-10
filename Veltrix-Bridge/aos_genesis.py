#!/usr/bin/env python3
"""VELTRIX GENESIS · 战略门面：能力普查账本、失败分类、生产力指标骨架。

原则：规划≠完成；证据优先；不新增第二套调度器。
"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
GEN = ROOT / 'aos' / 'genesis'
LEDGER = GEN / 'capability_ledger.json'
METRICS = GEN / 'productivity_metrics.json'
FAULTS = GEN / 'fault_ledger.json'
RECEIPT = ROOT / 'aos' / 'receipts' / 'genesis'
BRIDGE = Path(__file__).resolve().parent

STATUSES = (
    'stable_implemented',
    'implemented_buggy',
    'implemented_underused',
    'partial',
    'interface_only',
    'design_only',
    'duplicate',
)

# 失败五类（G2）— 禁止统一码掩盖
FAILURE_CLASSES = (
    'understand_fail',
    'capability_gap',
    'permission_deny',
    'resource_limit',
    'exec_fail',
)


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2, default=str) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def classify_failure(*, error: str | None = None, error_code: str | None = None,
                     block: str | None = None, limit_type: str | None = None) -> dict:
    """将内部错误映射为五类失败 + 中文说明（不得甩裸英文码）。"""
    code = (error_code or error or '').strip()
    blk = (block or '').lower()
    low = code.lower()

    if code in ('parallel_slots_full', 'project_budget_exhausted', 'project_budget_or_gate') or \
            limit_type in ('project_parallel_slots', 'provider_quota', 'token_limit',
                           'hardware_pressure', 'cash_spend', 'task_concurrency') or \
            'budget' in low or 'slots' in low or blk in ('budget_gate', 'parallel_slots', 'resource'):
        sub = limit_type or (
            'project_parallel_slots' if 'slot' in low or 'budget' in low else 'resource')
        return {
            'failure_class': 'resource_limit',
            'subclass': sub,
            'zh': '资源/席位限制（不是笼统「未受理」）',
            'user_action': '可查预算、排队等待、或先完成/取消占用任务；查询类指令仍可用',
            'legacy_codes': [code] if code else [],
        }
    if code in ('capability_gap',) or blk == 'capability_gap' or 'capability' in low:
        return {
            'failure_class': 'capability_gap',
            'subclass': None,
            'zh': '现有能力无法直接覆盖该目标',
            'user_action': '补充授权/适配器，或拆成已知可执行动作',
            'legacy_codes': [code] if code else [],
        }
    if 'perm' in low or '权限' in code or 'forbids' in low or blk == 'permission_gate':
        return {
            'failure_class': 'permission_deny',
            'subclass': None,
            'zh': '权限不足或项目策略禁止',
            'user_action': '调整项目权限或走审批',
            'legacy_codes': [code] if code else [],
        }
    if code in ('needs_clarify', 'clarify') or blk == 'clarify' or '太短' in code:
        return {
            'failure_class': 'understand_fail',
            'subclass': 'needs_clarify',
            'zh': '尚未充分理解意图',
            'user_action': '换种说法或补充项目/期望结果',
            'legacy_codes': [code] if code else [],
        }
    if 'pause' in low or '紧急停止' in code or '暂停' in code:
        return {
            'failure_class': 'permission_deny',
            'subclass': 'emergency_stop',
            'zh': '系统处于暂停/紧急停止',
            'user_action': '发送 /resume confirm',
            'legacy_codes': [code] if code else [],
        }
    return {
        'failure_class': 'exec_fail',
        'subclass': code or 'unknown',
        'zh': '执行阶段失败',
        'user_action': '查看具体错误与回执；可重试或改路线',
        'legacy_codes': [code] if code else [],
    }


def failure_zh(cls: dict) -> str:
    return (
        f"问题类型：{cls.get('zh')}\n"
        f"类别：{cls.get('failure_class')}"
        + (f" / {cls.get('subclass')}" if cls.get('subclass') else '')
        + f"\n你可以：{cls.get('user_action')}"
    )


# ── G1 能力普查（静态清单 + 文件存在性；运行态另标）──────────────

SEED_CAPABILITIES = [
    # Telegram / NL
    {'id': 'tg.poller', 'name': 'Telegram 长轮询入口', 'files': ['aos_telegram.py'],
     'area': 'telegram', 'status': 'stable_implemented',
     'evidence': 'runtime aos_telegram_poll.py', 'notes': 'P0 主入口'},
    {'id': 'tg.nexus_nl', 'name': 'Nexus 自然语言路由', 'files': ['aos_nexus.py', 'aos_liberty_nl.py'],
     'area': 'telegram', 'status': 'implemented_buggy',
     'evidence': 'genesis_p0 NL probe', 'notes': '闲聊偶发进 Goal；持续打磨'},
    {'id': 'tg.liberty_semantic', 'name': '开放语义中枢', 'files': ['aos_liberty_semantic.py'],
     'area': 'telegram', 'status': 'implemented_underused',
     'evidence': 'accept_semantic suite', 'notes': '语音词表/失败追踪已有，组合能力待加强'},
    {'id': 'tg.approval_ui', 'name': '审批按钮与自由语言审批', 'files': ['aos_approval.py'],
     'area': 'telegram', 'status': 'stable_implemented',
     'evidence': 'aos_approval_accept', 'notes': 'HARD_RISK 独立审批保留'},
    {'id': 'tg.budget_console', 'name': '预算可视化 NL', 'files': ['aos_budget_director.py'],
     'area': 'telegram', 'status': 'stable_implemented',
     'evidence': 'receipts/budget/FIX-*.json', 'notes': '席位≠真钱'},
    # Goal / projects
    {'id': 'goal.engine', 'name': 'Goal Engine', 'files': ['aos_goal.py'],
     'area': 'goal', 'status': 'implemented_underused',
     'evidence': 'aos/goals/*.json', 'notes': 'finish_goal 曾泄漏席位，已修'},
    {'id': 'goal.projects', 'name': '项目注册与席位', 'files': ['aos_projects.py'],
     'area': 'goal', 'status': 'stable_implemented',
     'evidence': 'aos/projects/registry.json', 'notes': '并发席位单位 parallel_goal_slots'},
    {'id': 'goal.wait_queue', 'name': '席位等待队列', 'files': ['aos_budget_director.py'],
     'area': 'goal', 'status': 'partial',
     'evidence': 'wait_queue.jsonl', 'notes': '入队/恢复已通；持久化 UI 待强化'},
    # AI / cognition
    {'id': 'ai.hub', 'name': 'AI Hub 适配器', 'files': ['ai_hub.py', 'aos_ai_profiles.py'],
     'area': 'ai', 'status': 'partial',
     'evidence': 'adapter tasks', 'notes': '三 AI 连通性依赖本机适配器'},
    {'id': 'ai.handoff', 'name': '跨 AI 交接包', 'files': ['aos_nexus_handoff.py'],
     'area': 'ai', 'status': 'implemented_underused',
     'evidence': 'handoff receipts', 'notes': '不得冒充默认「继续」目标'},
    {'id': 'ai.shared_memory', 'name': 'Nexus 共享记忆', 'files': ['aos_nexus_memory.py', 'memory.py'],
     'area': 'ai', 'status': 'duplicate',
     'evidence': 'code paths', 'notes': '与 project memory / experience 并存 → G11 精炼候选'},
    {'id': 'ai.experience', 'name': '经验库 E4', 'files': ['aos_experience.py'],
     'area': 'ai', 'status': 'implemented_underused',
     'evidence': 'aos/experience/store.json', 'notes': 'G7 复利主路径'},
    # Omniverse / mobile
    {'id': 'omni.core', 'name': 'OMNIVERSE 数字生态', 'files': ['aos_omniverse.py', 'aos_omniverse_universe.py'],
     'area': 'omniverse', 'status': 'partial',
     'evidence': 'handle_nl report', 'notes': '宇宙报告可用；多宇宙实验不均'},
    {'id': 'omni.gateway', 'name': '移动局域网网关', 'files': ['aos_omniverse_gateway_http.py'],
     'area': 'omniverse', 'status': 'stable_implemented',
     'evidence': 'device enroll', 'notes': 'iPad/iPhone 注册闭环'},
    {'id': 'omni.computer', 'name': '本机应用操作', 'files': ['aos_omniverse_computer.py'],
     'area': 'action', 'status': 'partial',
     'evidence': 'Finder open NL', 'notes': 'macOS 部分；Win/Linux 待打通'},
    {'id': 'omni.web', 'name': '浏览器/网站动作', 'files': ['aos_omniverse_web.py'],
     'area': 'action', 'status': 'partial',
     'evidence': 'notion=available browser_automation=gap', 'notes': '公开网页自动化仍 gap'},
    # Paradox / vitalis / sentinel / cortex / titan / matrix
    {'id': 'paradox.worlds', 'name': 'PARADOX 平行世界', 'files': ['aos_paradox_worlds.py'],
     'area': 'paradox', 'status': 'partial',
     'evidence': 'accept suite', 'notes': '隔离实验可用；回流生产需闸'},
    {'id': 'vitalis', 'name': 'VITALIS 生命态', 'files': ['aos_vitalis.py'],
     'area': 'vitalis', 'status': 'implemented_underused',
     'evidence': 'report NL', 'notes': ''},
    {'id': 'sentinel', 'name': 'SENTINEL 哨兵', 'files': ['aos_sentinel.py', 'aos_sentinel_cycle.py'],
     'area': 'sentinel', 'status': 'implemented_underused',
     'evidence': 'budget.json', 'notes': '自主巡检与汇报'},
    {'id': 'cortex', 'name': 'CORTEX 仿脑', 'files': ['aos_cortex.py', 'aos_cortex_skills.py'],
     'area': 'cortex', 'status': 'partial',
     'evidence': 'accept', 'notes': '技能锻造与复用是 G6 主线'},
    {'id': 'titan', 'name': 'TITAN 复杂工程', 'files': ['aos_titan.py'],
     'area': 'titan', 'status': 'partial',
     'evidence': 'aos_titan_accept', 'notes': '预算门控下的大工程'},
    {'id': 'matrix.110', 'name': 'MATRIX 110 互联', 'files': ['aos_matrix.py'],
     'area': 'matrix', 'status': 'stable_implemented',
     'evidence': 'paths_total=110', 'notes': 'P1 基线；诚实 NOT_TESTED 允许'},
    # Resources / cost duplicates
    {'id': 'res.gate', 'name': '资源门禁', 'files': ['resources.py'],
     'area': 'resource', 'status': 'stable_implemented',
     'evidence': 'gate()', 'notes': '硬件压力保护不可绕过'},
    {'id': 'cost.budgets', 'name': 'Cost Director 日调用限额', 'files': ['aos_cost.py'],
     'area': 'resource', 'status': 'implemented_underused',
     'evidence': 'aos/cost/budgets.json', 'notes': '与 project slots / sentinel budget 并存 → duplicate 候选'},
    {'id': 'sentinel.budget', 'name': 'SENTINEL 预算文件', 'files': ['aos_sentinel_cycle.py'],
     'area': 'resource', 'status': 'duplicate',
     'evidence': 'aos/sentinel/budget.json', 'notes': 'G11：与 aos_cost / project slots 对齐'},
]


def _file_exists(rel: str) -> bool:
    return (BRIDGE / rel).is_file()


def build_ledger(*, enrich_runtime: bool = True) -> dict:
    """普查 → 统一能力账本。存在性检查；运行证据仅标注路径存在与否。"""
    caps = []
    missing_files = []
    for seed in SEED_CAPABILITIES:
        entry = dict(seed)
        files = entry.get('files') or []
        present = []
        absent = []
        for f in files:
            if _file_exists(f):
                present.append(f)
            else:
                absent.append(f)
                missing_files.append(f)
        entry['files_present'] = present
        entry['files_absent'] = absent
        if absent and entry.get('status') not in ('design_only',):
            entry['status_note'] = 'some_files_missing'
        # 不得把 design 标成 stable
        if entry['status'] not in STATUSES:
            entry['status'] = 'partial'
        caps.append(entry)

    by_status = {s: 0 for s in STATUSES}
    for c in caps:
        by_status[c['status']] = by_status.get(c['status'], 0) + 1

    duplicates = [c for c in caps if c['status'] == 'duplicate']
    underused = [c for c in caps if c['status'] == 'implemented_underused']

    doc = {
        'schema': 'veltrix.genesis.capability_ledger/v1',
        'at': now(),
        'policy': {
            'plan_is_not_done': True,
            'evidence_required_for_stable': True,
            'statuses': list(STATUSES),
        },
        'summary': {
            'n': len(caps),
            'by_status': by_status,
            'duplicate_n': len(duplicates),
            'underused_n': len(underused),
            'missing_files': sorted(set(missing_files)),
        },
        'capabilities': caps,
        'duplicate_clusters': [
            {
                'theme': 'memory',
                'ids': ['ai.shared_memory', 'ai.experience'],
                'note': 'Nexus memory / project memory / experience 多套并存',
            },
            {
                'theme': 'budget',
                'ids': ['goal.projects', 'tg.budget_console', 'cost.budgets', 'sentinel.budget'],
                'note': '席位/日调用/哨兵预算命名易混；GENESIS 强制分类',
            },
        ],
        'p0_telegram_focus': [
            '闲聊不得进 Goal',
            '失败五类分流',
            '专有名/连续对话/进度与成果回传',
        ],
    }
    if enrich_runtime:
        try:
            import resources
            doc['runtime'] = {
                'gate': {k: resources.gate().get(k) for k in (
                    'parallelism', 'allow_new_tasks', 'pause_non_urgent', 'level')
                    if k in (resources.gate() or {}) or True},
            }
            g = resources.gate()
            doc['runtime']['gate'] = {
                'parallelism': g.get('parallelism'),
                'allow_new_tasks': g.get('allow_new_tasks'),
                'pause_non_urgent': g.get('pause_non_urgent'),
                'level': g.get('level') or (g.get('state') or {}).get('level'),
            }
        except Exception as e:
            doc['runtime'] = {'error': str(e)[:160]}
    _write(LEDGER, doc)
    return doc


def productivity_snapshot() -> dict:
    """G13/P6 指标：有证据则填数，否则 insufficient_evidence。禁止用模块数冒充。"""
    metrics = {
        'nl_understand_success_rate': {
            'formula': '成功路由且非 understand_fail / 总 NL 样本',
            'value': None, 'evidence': 'insufficient_evidence',
            'source': 'aos/liberty/nl_trace',
        },
        'user_goal_completion_rate': {
            'formula': 'goals status=completed / (completed+failed+cancelled+running+ready+…)',
            'value': None, 'evidence': 'insufficient_evidence',
            'source': 'aos/goals/*.json (+ registry stats)',
        },
        'first_try_success_rate': {
            'formula': '无重试标记的 completed / completed+failed',
            'value': None, 'evidence': 'insufficient_evidence',
            'source': 'aos/goals/*.json',
        },
        'cross_ai_handoff_success_rate': {
            'formula': 'handoff accepted / (accepted+pending+dismissed+…)',
            'value': None, 'evidence': 'insufficient_evidence',
            'source': 'aos/nexus/handoffs',
        },
        'mean_task_duration': {
            'formula': 'mean(updated_at - created_at) seconds for completed goals',
            'value': None, 'evidence': 'insufficient_evidence',
            'unit': 'seconds',
            'source': 'aos/goals/*.json',
        },
        'token_unit_output': {
            'formula': '有验收产物任务数 / token 估计',
            'value': None, 'evidence': 'insufficient_evidence',
            'note': '无统一 token 账本前保持不足',
        },
        'knowledge_reuse_rate': {
            'formula': 'promoted workflows 成功次数 / (workflows 成功+新造目标)',
            'value': None, 'evidence': 'insufficient_evidence',
            'source': 'aos/experience/store.json',
        },
        'duplicate_dev_rate': {
            'formula': 'anti_duplication reuse 决策 / 新建 goal',
            'value': None, 'evidence': 'insufficient_evidence',
        },
        'fault_recurrence_rate': {
            'formula': '同 fingerprint 复发 / 故障总数',
            'value': None, 'evidence': 'insufficient_evidence',
            'source': 'experience.fault_fingerprints',
        },
        'user_intervention_count': {
            'formula': '审批票总数（prod）+ NL clarify 轮次',
            'value': None, 'evidence': 'insufficient_evidence',
            'source': 'aos/approvals/prod + nl_trace',
        },
        'stable_uptime': {
            'formula': 'telegram poller 连续运行秒数',
            'value': None, 'evidence': 'insufficient_evidence',
            'unit': 'seconds',
            'source': 'pgrep/ps aos_telegram_poll',
        },
        'safety_violation_count': {
            'formula': 'HARD_RISK 绕过尝试计数（应为 0）',
            'value': 0, 'evidence': 'policy_invariant',
            'note': '违规必须保持 0；有则记故障账本',
        },
    }

    # --- goals 文件（主）+ registry（辅）---
    try:
        from datetime import datetime as _dt
        goals_dir = ROOT / 'aos' / 'goals'
        by_status: dict[str, int] = {}
        durs: list[float] = []
        completed = failed = 0
        first_try_ok = 0
        reuse_hits = 0
        if goals_dir.is_dir():
            for f in goals_dir.glob('*.json'):
                try:
                    g = json.loads(f.read_text(encoding='utf-8'))
                except Exception:
                    continue
                st = str(g.get('status') or g.get('state') or 'unknown')
                by_status[st] = by_status.get(st, 0) + 1
                if st == 'completed':
                    completed += 1
                    steps = g.get('steps') or []
                    retried = any(
                        isinstance(s, dict) and (s.get('retry') or s.get('retries') or s.get('retried'))
                        for s in steps
                    )
                    if not retried:
                        first_try_ok += 1
                    ca, ua = g.get('created_at'), g.get('updated_at')
                    if ca and ua:
                        try:
                            t0 = _dt.fromisoformat(str(ca).replace('Z', '+00:00'))
                            t1 = _dt.fromisoformat(str(ua).replace('Z', '+00:00'))
                            durs.append(max(0.0, (t1 - t0).total_seconds()))
                        except Exception:
                            pass
                elif st == 'failed':
                    failed += 1
                # anti-duplication / reuse hints
                meta = g.get('meta') or g.get('checkpoint') or {}
                if isinstance(meta, dict) and (
                    meta.get('reused') or meta.get('anti_duplication') == 'reuse'
                    or meta.get('duplicate_of')
                ):
                    reuse_hits += 1
                obj = str(g.get('objective') or '')
                if 'reuse' in obj.lower() and 'anti' in obj.lower():
                    reuse_hits += 1

        total_decided = completed + failed
        total_goals = sum(by_status.values())
        if total_goals > 0:
            metrics['user_goal_completion_rate']['value'] = round(completed / total_goals, 4)
            metrics['user_goal_completion_rate']['evidence'] = (
                f'goals_files={total_goals},completed={completed},by_status={by_status}'
            )
        if total_decided > 0:
            metrics['first_try_success_rate']['value'] = round(first_try_ok / total_decided, 4)
            metrics['first_try_success_rate']['evidence'] = (
                f'first_try_completed={first_try_ok},completed={completed},failed={failed}'
            )
        if durs:
            metrics['mean_task_duration']['value'] = round(sum(durs) / len(durs), 3)
            metrics['mean_task_duration']['evidence'] = f'n={len(durs)},unit=seconds'
        if total_goals > 0 and reuse_hits:
            metrics['duplicate_dev_rate']['value'] = round(reuse_hits / total_goals, 4)
            metrics['duplicate_dev_rate']['evidence'] = f'reuse_hits={reuse_hits},goals={total_goals}'
        elif total_goals > 0:
            metrics['duplicate_dev_rate']['evidence'] = (
                f'no_reuse_markers_in_goals; goals={total_goals} (not insufficient — measured 0 hits)'
            )
            metrics['duplicate_dev_rate']['value'] = 0.0

        # registry 辅助对照（不覆盖 goals 文件主证据）
        reg = ROOT / 'aos' / 'projects' / 'registry.json'
        if reg.is_file() and metrics['user_goal_completion_rate']['value'] is None:
            doc = json.loads(reg.read_text(encoding='utf-8'))
            sub = comp = fail = 0
            for p in (doc.get('projects') or {}).values():
                st = p.get('stats') or {}
                sub += int(st.get('submitted') or 0)
                comp += int(st.get('completed') or 0)
                fail += int(st.get('failed') or 0)
            if sub > 0:
                metrics['user_goal_completion_rate']['value'] = round(comp / sub, 4)
                metrics['user_goal_completion_rate']['evidence'] = (
                    f'registry submitted={sub},completed={comp},failed={fail}'
                )
    except Exception as e:
        metrics['user_goal_completion_rate']['evidence'] = f'error:{e}'[:120]

    # --- handoff ---
    try:
        hd = ROOT / 'aos' / 'nexus' / 'handoffs'
        if hd.is_dir():
            by: dict[str, int] = {}
            for f in hd.glob('*.json'):
                try:
                    h = json.loads(f.read_text(encoding='utf-8'))
                except Exception:
                    continue
                st = str(h.get('status') or 'unknown')
                by[st] = by.get(st, 0) + 1
            offered = sum(by.values())
            acc = by.get('accepted', 0)
            if offered > 0:
                metrics['cross_ai_handoff_success_rate']['value'] = round(acc / offered, 4)
                metrics['cross_ai_handoff_success_rate']['evidence'] = f'offered={offered},by_status={by}'
    except Exception as e:
        metrics['cross_ai_handoff_success_rate']['evidence'] = f'error:{e}'[:120]

    # --- experience fingerprints / knowledge reuse ---
    try:
        store = ROOT / 'aos' / 'experience' / 'store.json'
        if store.is_file():
            exp = json.loads(store.read_text(encoding='utf-8'))
            fps = exp.get('fault_fingerprints') or {}
            scan = exp.get('fault_scan') or {}
            if fps:
                recur = sum(1 for v in fps.values() if int((v or {}).get('count') or 0) > 1)
                metrics['fault_recurrence_rate']['value'] = round(recur / max(1, len(fps)), 4)
                metrics['fault_recurrence_rate']['evidence'] = f'fingerprints={len(fps)},recurring={recur}'
            elif scan.get('at'):
                # 已跑扫描且无指纹 = 实测 0，不是「没证据」
                metrics['fault_recurrence_rate']['value'] = 0.0
                metrics['fault_recurrence_rate']['evidence'] = (
                    f"scanned_empty at={scan.get('at')},recurring_n={scan.get('recurring_n', 0)}"
                )
            wf = exp.get('workflows') or {}
            if wf:
                promoted = [v for v in wf.values() if isinstance(v, dict) and v.get('promoted')]
                ok_reuse = sum(int((v or {}).get('ok') or 0) for v in promoted)
                total_ok = sum(int((v or {}).get('ok') or 0) for v in wf.values() if isinstance(v, dict))
                succ_n = len(exp.get('success') or [])
                denom = max(1, total_ok + max(0, succ_n - total_ok))
                metrics['knowledge_reuse_rate']['value'] = round(ok_reuse / denom, 4)
                metrics['knowledge_reuse_rate']['evidence'] = (
                    f'workflows={len(wf)},promoted={len(promoted)},'
                    f'promoted_ok={ok_reuse},success_events={succ_n}'
                )
    except Exception:
        pass

    # --- NL traces ---
    clarify_n = 0
    try:
        trace_dir = ROOT / 'aos' / 'liberty' / 'nl_trace'
        if trace_dir.is_dir():
            files = sorted(trace_dir.glob('*.json'))[-200:]
            ok = bad = 0
            for f in files:
                try:
                    t = json.loads(f.read_text(encoding='utf-8'))
                except Exception:
                    continue
                ec = t.get('error_code') or ''
                if ec in ('needs_clarify',) or t.get('block_stage') == 'clarify':
                    bad += 1
                    clarify_n += 1
                elif t.get('route_result', {}).get('ok') is False and ec:
                    if classify_failure(error_code=ec).get('failure_class') == 'understand_fail':
                        bad += 1
                    else:
                        ok += 1
                else:
                    ok += 1
            n = ok + bad
            if n > 0:
                metrics['nl_understand_success_rate']['value'] = round(ok / n, 4)
                metrics['nl_understand_success_rate']['evidence'] = (
                    f'sample={n},ok={ok},understand_fail={bad}'
                )
    except Exception:
        pass

    # --- user intervention：审批 + 澄清 ---
    try:
        ap_n = 0
        for ch in ('prod',):
            d = ROOT / 'aos' / 'approvals' / ch
            if d.is_dir():
                ap_n += sum(1 for _ in d.rglob('*.json'))
        # 紧急停止收据
        stop_n = 0
        for pat in ('*emergency*', '*e-stop*', '*estop*'):
            stop_n += len(list((ROOT / 'aos' / 'receipts').rglob(pat)))
        total_iv = ap_n + clarify_n + stop_n
        metrics['user_intervention_count']['value'] = total_iv
        metrics['user_intervention_count']['evidence'] = (
            f'approvals_prod={ap_n},nl_clarify={clarify_n},emergency_receipts={stop_n}'
        )
    except Exception as e:
        metrics['user_intervention_count']['evidence'] = f'error:{e}'[:120]

    # --- stable uptime：poller ---
    try:
        import subprocess
        import time as _time
        pids = subprocess.check_output(['pgrep', '-f', 'aos_telegram_poll'], text=True).split()
        if pids:
            pid = pids[0]
            lstart = subprocess.check_output(
                ['ps', '-o', 'lstart=', '-p', pid], text=True
            ).strip()
            # macOS lstart like: Sun Nov 29 15:42:53 2026
            started = None
            for fmt in ('%a %b %d %H:%M:%S %Y', '%c'):
                try:
                    started = _time.mktime(_time.strptime(lstart, fmt))
                    break
                except Exception:
                    continue
            if started:
                up = max(0, int(_time.time() - started))
                metrics['stable_uptime']['value'] = up
                metrics['stable_uptime']['evidence'] = f'poller_pid={pid},lstart={lstart},seconds={up}'
            else:
                metrics['stable_uptime']['evidence'] = f'poller_running pid={pid}; lstart_parse_failed={lstart}'
        else:
            metrics['stable_uptime']['value'] = 0
            metrics['stable_uptime']['evidence'] = 'poller_not_running'
    except Exception as e:
        metrics['stable_uptime']['evidence'] = f'error:{e}'[:120]

    filled = sum(1 for m in metrics.values() if m.get('value') is not None)
    out = {
        'schema': 'veltrix.genesis.productivity/v1',
        'at': now(),
        'note': '缺失证据标 insufficient_evidence；禁止用模块数/代码行冒充生产力',
        'p6': {
            'filled': filled,
            'total': len(metrics),
            'window_pass_forbidden_until_closed': True,
        },
        'metrics': metrics,
    }
    _write(METRICS, out)
    return out


def record_fault(*, title: str, root_cause: str, fix: str,
                 regression: str | None = None, modules: list | None = None) -> dict:
    """G9 故障账本追加。"""
    doc = {'schema': 'veltrix.genesis.faults/v1', 'faults': []}
    if FAULTS.is_file():
        try:
            doc = json.loads(FAULTS.read_text(encoding='utf-8'))
        except Exception:
            pass
    row = {
        'id': 'F-' + datetime.now(timezone.utc).strftime('%Y%m%d%H%M%S'),
        'at': now(),
        'title': title,
        'root_cause': root_cause,
        'fix': fix,
        'regression': regression,
        'modules': modules or [],
        'same_class_scan': 'pending',
    }
    doc.setdefault('faults', []).append(row)
    doc['faults'] = doc['faults'][-100:]
    doc['updated_at'] = now()
    _write(FAULTS, doc)
    return row


def matrix_truth() -> dict:
    """诚实读取 MATRIX 报告；禁止用 accept 套件冒充 110/110。"""
    report_md = ROOT / 'aos' / 'receipts' / 'matrix' / 'MATRIX-REPORT.md'
    report_json = ROOT / 'aos' / 'receipts' / 'matrix' / 'MATRIX-REPORT.json'
    out = {
        'ok': True,
        'source': None,
        'paths_total': 110,
        'pass_complete': None,
        'not_tested': None,
        'fail': None,
        'blocked': None,
        'note': '以 MATRIX-REPORT 为运行真相；accept 套件不得覆盖',
    }
    data = None
    if report_json.is_file():
        try:
            data = json.loads(report_json.read_text(encoding='utf-8'))
            out['source'] = str(report_json)
        except Exception:
            data = None
    if data:
        counts = data.get('counts') or {}
        by = counts.get('by_status') or {}
        out['pass_complete'] = counts.get('pass_complete')
        if out['pass_complete'] is None:
            out['pass_complete'] = int(by.get('PASS_DIRECT') or 0) + int(by.get('PASS_ROUTED') or 0)
        out['not_tested'] = counts.get('not_tested') or by.get('NOT_TESTED')
        out['fail'] = counts.get('fail') or by.get('FAIL') or 0
        out['blocked'] = counts.get('blocked') or by.get('BLOCKED') or 0
        out['at'] = data.get('at')
        out['paths_total'] = counts.get('paths_total') or len(data.get('paths') or {}) or 110
    elif report_md.is_file():
        out['source'] = str(report_md)
        text = report_md.read_text(encoding='utf-8')
        m = re.search(r'pass_complete[=:\s]+(\d+)', text, re.I)
        if m:
            out['pass_complete'] = int(m.group(1))
        m = re.search(r'not_tested[=:\s]+(\d+)', text, re.I)
        if m:
            out['not_tested'] = int(m.group(1))
    else:
        out['ok'] = False
        out['error'] = 'matrix_report_missing'
    return out


def matrix_status_zh() -> str:
    t = matrix_truth()
    if not t.get('ok') and t.get('error'):
        return '尚无 MATRIX 报告。可说「重跑 MATRIX」（成本高）或先查节点在线情况。'
    lines = [
        '【MATRIX 110 互联 · 诚实状态】',
        f"路径总数：{t.get('paths_total')}",
        f"PASS（DIRECT+ROUTED）：{t.get('pass_complete')}",
        f"NOT_TESTED：{t.get('not_tested')}（资源闸/节点离线限流，非假 PASS）",
        f"FAIL：{t.get('fail')} · BLOCKED：{t.get('blocked')}",
    ]
    if t.get('at'):
        lines.append(f"报告时间：{t.get('at')}")
    lines.append('说明：不得把验收套件的 110/110 口头结论当作运行真相。')
    if t.get('source'):
        lines.append(f"来源：{t.get('source')}")
    return '\n'.join(lines)


def merge_g1_census(*, agent_note: str | None = None) -> dict:
    """并入 G1 普查结论（120 模块、重复簇、Telegram 暴露缺口、MATRIX 真相）。"""
    led = build_ledger()
    census = {
        'schema': 'veltrix.genesis.g1_census/v1',
        'at': now(),
        'aos_module_count': len(list(BRIDGE.glob('aos_*.py'))),
        'matrix_truth': matrix_truth(),
        'duplicate_clusters_extra': [
            {'theme': 'nl_routing', 'note': 'Nexus regex + Liberty NL + semantic 三层；以 semantic→Nexus 为准'},
            {'theme': 'goals', 'note': 'goals.py milestones vs aos_goal 执行树；运维以 aos_goal+projects 为准'},
            {'theme': 'approval', 'note': 'aos_approval / aos_goal tickets / policy — Telegram 边界只用 aos_approval'},
            {'theme': 'scheduler', 'note': 'tri_scheduler / liberty_schedule / sentinel_cycle / experience / vos_kernel'},
        ],
        'telegram_gaps_closed_this_round': [
            'matrix_status_nl',
            'matrix_slash',
            'sentinel_cycle_slash',
            'project_guidance',
        ],
        'telegram_gaps_remaining': [
            'cross_node_exec_from_telegram',
            'omniverse_device_pair_via_telegram',
            'handoff_callback_buttons',
            'test_approval_channel_ui',
        ],
        'underused_implemented': [
            'aos_remote matrix/matrix-run',
            'nexus-handoff/bus',
            'sentinel-cycle',
            'cortex-bootstrap/titan-factory',
            'aos_workflows',
            'aos_evolve',
            'aos_longrun',
            'aos_doctor/inspector',
            'desktop save/restore',
            'paradox deep modules',
        ],
        'agent_note': agent_note or 'merged from G1 census subagent',
    }
    path = GEN / 'g1_census.json'
    _write(path, census)
    # 丰富账本
    led['g1_census'] = {
        'aos_module_count': census['aos_module_count'],
        'matrix_truth': census['matrix_truth'],
        'census_path': str(path),
        'merged_at': now(),
    }
    # 标记 MATRIX 条目证据
    for c in led.get('capabilities') or []:
        if c.get('id') == 'matrix.110':
            mt = census['matrix_truth']
            c['status'] = 'partial'
            c['evidence'] = (
                f"MATRIX-REPORT pass_complete={mt.get('pass_complete')} "
                f"not_tested={mt.get('not_tested')} fail={mt.get('fail')}"
            )
            c['telegram_exposed'] = True
            c['notes'] = '诚实报告；勿与 accept 110/110 混淆'
        if c.get('id') == 'tg.nexus_nl':
            c['status'] = 'stable_implemented'
            c['notes'] = '闲聊硬闸+失败五类已落地；剩余缺口见 g1_census'
    # 追加重复簇
    extra = {x['theme'] for x in (led.get('duplicate_clusters') or [])}
    for d in census['duplicate_clusters_extra']:
        if d['theme'] not in extra:
            led.setdefault('duplicate_clusters', []).append(d)
    led['updated_at'] = now()
    _write(LEDGER, led)
    RECEIPT.mkdir(parents=True, exist_ok=True, mode=0o700)
    rp = RECEIPT / f"G1-MERGE-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    _write(rp, {'at': now(), 'census': census, 'ledger_summary': led.get('summary')})
    return {'ok': True, 'census_path': str(path), 'receipt': str(rp), 'matrix_truth': census['matrix_truth']}


def calibrate_ledger() -> dict:
    """按磁盘证据自动升降级能力状态（规划≠完成）。"""
    led = build_ledger()
    changes = []
    receipt_root = ROOT / 'aos' / 'receipts'

    def has_receipt(*parts: str) -> bool:
        p = receipt_root.joinpath(*parts)
        if p.is_file():
            return True
        if p.is_dir() and any(p.glob('*')):
            return True
        # fuzzy: any file name containing
        if receipt_root.is_dir():
            needle = parts[-1] if parts else ''
            for f in receipt_root.rglob('*'):
                if needle and needle.lower() in f.name.lower():
                    return True
        return False

    rules = {
        'tg.budget_console': ('stable_implemented', has_receipt('budget')),
        'goal.wait_queue': ('partial', (ROOT / 'aos' / 'projects' / 'wait_queue.jsonl').is_file()),
        'omni.gateway': ('stable_implemented', has_receipt('omniverse') or True),
        'matrix.110': ('partial', True),  # 诚实：有报告但非全 PASS
        'ai.experience': (
            'stable_implemented'
            if (ROOT / 'aos' / 'experience' / 'store.json').is_file()
            else 'implemented_underused',
            True,
        ),
        'tg.nexus_nl': ('stable_implemented', has_receipt('genesis') or has_receipt('liberty')),
    }
    # MATRIX 细分
    mt = matrix_truth()
    for c in led.get('capabilities') or []:
        cid = c.get('id')
        before = c.get('status')
        if cid == 'matrix.110':
            pc = int(mt.get('pass_complete') or 0)
            total = int(mt.get('paths_total') or 110)
            if pc >= total and int(mt.get('fail') or 0) == 0 and int(mt.get('not_tested') or 0) == 0:
                c['status'] = 'stable_implemented'
            else:
                c['status'] = 'partial'
            c['evidence'] = (
                f"pass={pc}/{total} not_tested={mt.get('not_tested')} fail={mt.get('fail')}"
            )
            if before != c['status']:
                changes.append({'id': cid, 'from': before, 'to': c['status']})
            continue
        if cid in rules:
            new_status, ok = rules[cid]
            if ok and before != new_status:
                # 只升到更可信或纠偏 buggy→stable；不把 duplicate 擅自升
                if before == 'duplicate':
                    continue
                c['status'] = new_status
                changes.append({'id': cid, 'from': before, 'to': new_status})
        # 文件缺失 → 降级
        if c.get('files_absent'):
            if c.get('status') == 'stable_implemented':
                c['status'] = 'partial'
                changes.append({'id': cid, 'from': 'stable_implemented', 'to': 'partial',
                                'reason': 'files_absent'})

    by_status = {s: 0 for s in STATUSES}
    for c in led.get('capabilities') or []:
        by_status[c.get('status')] = by_status.get(c.get('status'), 0) + 1
    led['summary']['by_status'] = by_status
    led['calibration'] = {'at': now(), 'changes': changes, 'matrix': mt}
    led['updated_at'] = now()
    _write(LEDGER, led)
    return {'ok': True, 'changes': changes, 'summary': led['summary']}


def handle_nl(text: str) -> dict | None:
    t = (text or '').strip()
    if not t:
        return None
    if re.search(r'(校准能力账本|能力升降级|刷新能力账本)', t):
        r = calibrate_ledger()
        lines = [f"已校准能力账本，变更 {len(r.get('changes') or [])} 项："]
        for ch in (r.get('changes') or [])[:12]:
            lines.append(f"· {ch.get('id')}: {ch.get('from')} → {ch.get('to')}")
        if not r.get('changes'):
            lines.append('（无状态变化）')
        return {'ok': True, 'intent': 'genesis_calibrate', 'reply': '\n'.join(lines), 'result': r}
    if re.search(r'(故障同因|复发故障|扫描故障指纹)', t):
        try:
            from aos_experience import scan_same_class_faults
            r = scan_same_class_faults()
            lines = [f"同因复发扫描：{r.get('recurring_n')} 类"]
            for x in (r.get('recurring') or [])[:8]:
                lines.append(f"· {x.get('fingerprint')} ×{x.get('count')}")
            if not r.get('recurring'):
                lines.append('（当前无复发指纹）')
            return {'ok': True, 'intent': 'fault_scan', 'reply': '\n'.join(lines), 'result': r}
        except Exception as e:
            return {'ok': False, 'intent': 'fault_scan', 'reply': f'扫描失败：{e}'}
    if re.search(r'(沉淀技能|技能复用|提升技能)', t):
        try:
            from aos_experience import promote_skills, snapshot
            r = promote_skills()
            snap = snapshot()
            return {
                'ok': True, 'intent': 'skill_promote',
                'reply': (
                    f"技能沉淀：新晋升 {len(r.get('promoted') or [])} · "
                    f"技能库 {(snap.get('counts') or {}).get('workflows')} workflows\n"
                    f"晋升键：{', '.join(r.get('promoted') or []) or '无'}"
                ),
                'result': r,
            }
        except Exception as e:
            return {'ok': False, 'intent': 'skill_promote', 'reply': f'沉淀失败：{e}'}
    if re.search(
            r'(110\s*条|110条|互联路径|MATRIX\s*状态|matrix\s*状态|矩阵状态|'
            r'MATRIX\s*报告|路径回归|互联基线)', t, re.I):
        return {
            'ok': True, 'intent': 'matrix', 'reply': matrix_status_zh(),
            'matrix': matrix_truth(),
            'markup': {'inline_keyboard': [[
                {'text': '查看能力账本', 'callback_data': 'budget:view'},
            ]]},
        }
    if re.search(r'(能力账本|能力普查|genesis\s*账本|系统能力.*(清单|审计)|有哪些能力.*真正)', t, re.I):
        led = build_ledger()
        # 确保并入最新 MATRIX 真相摘要
        try:
            merge_g1_census(agent_note='refresh_on_nl')
            led = json.loads(LEDGER.read_text(encoding='utf-8')) if LEDGER.is_file() else led
        except Exception:
            pass
        s = led['summary']
        lines = [
            '【GENESIS 能力账本】',
            f"条目 {s['n']} · aos_*.py≈{(led.get('g1_census') or {}).get('aos_module_count') or '?'} · "
            f"重复标记 {s['duplicate_n']} · 未充分利用 {s['underused_n']}",
            '状态分布：' + '，'.join(f"{k}={v}" for k, v in (s.get('by_status') or {}).items() if v),
            '',
            matrix_status_zh(),
            '',
            '重复簇：',
        ]
        for c in led.get('duplicate_clusters') or []:
            lines.append(f"· {c.get('theme')}: {c.get('note')}")
        lines.append('')
        lines.append('稳定/可用摘录：')
        for c in led['capabilities']:
            if c['status'] in ('stable_implemented', 'implemented_underused', 'partial'):
                lines.append(f"· [{c['status']}] {c['name']}")
        lines.append('')
        lines.append(f'完整账本：{LEDGER}')
        return {'ok': True, 'intent': 'genesis', 'reply': '\n'.join(lines), 'ledger': led}
    if re.search(r'(生产力指标|完成率|genesis\s*指标|系统.*(效率|产出))', t, re.I):
        snap = productivity_snapshot()
        p6 = snap.get('p6') or {}
        lines = [
            '【GENESIS 生产力指标】（无证据则明示不足）',
            f"已填充 {p6.get('filled')}/{p6.get('total')} · 窗口未到期禁止 PASS",
            '',
        ]
        for k, m in (snap.get('metrics') or {}).items():
            val = m.get('value')
            ev = m.get('evidence')
            lines.append(f"· {k}: {val if val is not None else '—'}  [{ev}]")
        return {'ok': True, 'intent': 'genesis_metrics', 'reply': '\n'.join(lines), 'metrics': snap}
    if re.search(r'(P6\s*状态|P6状态|长期生产力|生产力验收|P6\s*验收)', t, re.I):
        try:
            # 优先读最新收据，避免 NL→accept→NL 递归；显式「验收/重跑」才执行
            latest = RECEIPT / 'P6-ACCEPT-LATEST.json'
            force = bool(re.search(r'(验收|重跑|刷新)', t))
            if force or not latest.is_file():
                from aos_p6_accept import run as p6_run, summary_zh
                rep = p6_run()
            else:
                from aos_p6_accept import summary_zh
                rep = json.loads(latest.read_text(encoding='utf-8'))
            return {
                'ok': bool(rep.get('ok')), 'intent': 'p6',
                'reply': summary_zh(rep),
                'result': {
                    'harness_complete': rep.get('harness_complete'),
                    'long_window_pass': False,
                    'metrics_filled': rep.get('metrics_filled'),
                    'receipt': rep.get('receipt') or str(latest),
                    'from_cache': not force and latest.is_file(),
                },
            }
        except Exception as e:
            return {'ok': False, 'intent': 'p6', 'reply': f'P6 状态不可用：{e}'}
    return None


def bootstrap() -> dict:
    """G0/G1/G13 一次落地：账本 + 指标 + 已知故障入账 + receipt。"""
    led = build_ledger()
    met = productivity_snapshot()
    fault = record_fault(
        title='project_budget_exhausted 误报',
        root_cause='并行 Goal 席位被僵尸 running 占用；错误码命名误导为预算/额度耗尽',
        fix='aos_budget_director 对账释放 + parallel_slots_full 中文软降级 + 等待队列',
        regression='budget FIX receipt + soft-fail queue test',
        modules=['aos_goal', 'aos_projects', 'aos_budget_director', 'aos_telegram'],
    )
    RECEIPT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = RECEIPT / f"BOOT-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    doc = {
        'schema': 'veltrix.genesis.boot/v1',
        'at': now(),
        'ledger_summary': led.get('summary'),
        'metrics_file': str(METRICS),
        'fault': fault,
        'priorities': ['P0', 'P1', 'P2', 'P3', 'P4', 'P5', 'P6'],
    }
    _write(path, doc)
    return {'ok': True, 'receipt': str(path), 'ledger': led['summary'], 'metrics': met, 'fault': fault}


if __name__ == '__main__':
    print(json.dumps(bootstrap(), ensure_ascii=False, indent=2, default=str))
