#!/usr/bin/env python3
"""夜行 E2 · AI 能力画像与动态匹配（受 resources.gate 约束）。

维度基于真实任务成败累计；先验仅作冷启动，标注 prior=True，不作虚构成功。
禁止为刷样本制造无意义任务——本模块只提供匹配与记账接口。
"""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
LEARNING = ROOT / 'aos' / 'goals' / 'learning.json'

# 能力维度（与「夜行」E2 清单对齐）
CAPABILITIES = (
    'architecture',      # 架构设计
    'implementation',    # 代码实现
    'bugfix',         # 缺陷修复
    'gui',               # 图形界面
    'cross_platform',    # 跨平台
    'data',              # 数据处理
    'testing',           # 测试
    'tool_use',          # 工具调用
    'context',           # 上下文处理
    'success_rate',      # 实际任务成功率（汇总）
    'acceptance_rate',   # 独立验收通过率
    'speed',             # 执行速度（越高越好：1/latency 归一）
    'cost_efficiency',   # 费用/额度效率（低消耗高产出）
    'recovery',          # 失败恢复
)

# 任务类型 → 能力权重（总和不必为 1）
TASK_TYPE_WEIGHTS = {
    'architecture': {'architecture': 3, 'context': 2, 'implementation': 1},
    'implement': {'implementation': 3, 'tool_use': 2, 'bugfix': 1, 'context': 1},
    'bugfix': {'bugfix': 3, 'implementation': 2, 'testing': 1, 'recovery': 1},
    'gui': {'gui': 3, 'implementation': 2, 'cross_platform': 1},
    'cross_platform': {'cross_platform': 3, 'testing': 2, 'implementation': 1},
    'data': {'data': 3, 'tool_use': 2, 'testing': 1},
    'test': {'testing': 3, 'bugfix': 1, 'tool_use': 1},
    'review': {'architecture': 2, 'context': 2, 'bugfix': 1, 'acceptance_rate': 2},
    'ops': {'tool_use': 3, 'recovery': 2, 'speed': 1, 'cross_platform': 1},
    'general': {'success_rate': 2, 'context': 1, 'speed': 1, 'cost_efficiency': 1},
}

# 冷启动先验（非实测；仅在样本不足时混合，权重随样本衰减）
PRIORS = {
    'cursor': {
        'implementation': 0.7, 'bugfix': 0.65, 'tool_use': 0.75, 'context': 0.7,
        'architecture': 0.6, 'gui': 0.45, 'cross_platform': 0.55, 'data': 0.5,
        'testing': 0.55, 'recovery': 0.5, 'speed': 0.55, 'cost_efficiency': 0.45,
        'success_rate': 0.5, 'acceptance_rate': 0.5,
    },
    'codex': {
        'implementation': 0.75, 'bugfix': 0.7, 'architecture': 0.65, 'tool_use': 0.7,
        'context': 0.6, 'testing': 0.6, 'gui': 0.35, 'cross_platform': 0.5,
        'data': 0.55, 'recovery': 0.55, 'speed': 0.6, 'cost_efficiency': 0.5,
        'success_rate': 0.55, 'acceptance_rate': 0.55,
    },
    'deepseek': {
        'implementation': 0.65, 'bugfix': 0.6, 'architecture': 0.55, 'data': 0.65,
        'context': 0.55, 'tool_use': 0.5, 'testing': 0.5, 'cost_efficiency': 0.75,
        'speed': 0.7, 'gui': 0.3, 'cross_platform': 0.45, 'recovery': 0.5,
        'success_rate': 0.55, 'acceptance_rate': 0.5,
    },
}


def classify_task(text: str, intent: str | None = None) -> str:
    t = (text or '') + ' ' + (intent or '')
    rules = [
        (r'架构|设计模式|API\s*设计|拆模块', 'architecture'),
        (r'修复|bug|缺陷|报错|回归', 'bugfix'),
        (r'GUI|界面|SwiftUI|AppKit|前端', 'gui'),
        (r'跨平台|Windows|Linux|macos-vm|多系统', 'cross_platform'),
        (r'数据|CSV|JSON|解析|ETL', 'data'),
        (r'测试|pytest|验收|QA', 'test'),
        (r'审查|review|交叉审核', 'review'),
        (r'巡检|运维|SSH|节点|资源|swap', 'ops'),
        (r'实现|编写|编译|重构|开发|代码', 'implement'),
    ]
    for pat, kind in rules:
        if re.search(pat, t, re.I):
            return kind
    return 'general'


def _empty_cap() -> dict:
    return {c: {'ok': 0, 'fail': 0, 'latency_ms_sum': 0, 'n_latency': 0} for c in CAPABILITIES}


def load_profiles() -> dict:
    if LEARNING.is_file():
        try:
            doc = json.loads(LEARNING.read_text(encoding='utf-8'))
            return doc.get('ai_profiles') or {}
        except (OSError, ValueError):
            pass
    return {}


def save_profiles(profiles: dict) -> None:
    if LEARNING.is_file():
        try:
            doc = json.loads(LEARNING.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            doc = {}
    else:
        doc = {}
    doc['ai_profiles'] = profiles
    from datetime import datetime, timezone
    doc['updated_at'] = datetime.now(timezone.utc).isoformat()
    LEARNING.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = LEARNING.with_suffix('.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(LEARNING)


def ensure_profile(aid: str) -> dict:
    profiles = load_profiles()
    row = profiles.get(aid) or {
        'capabilities': _empty_cap(),
        'sessions': {'active': 0, 'max_seen': 0},
        'prior_only': True,
    }
    caps = row.setdefault('capabilities', _empty_cap())
    for c in CAPABILITIES:
        caps.setdefault(c, {'ok': 0, 'fail': 0, 'latency_ms_sum': 0, 'n_latency': 0})
    profiles[aid] = row
    save_profiles(profiles)
    return row


def record_capability(aid: str, capability: str, ok: bool, latency_ms: float | None = None) -> None:
    if capability not in CAPABILITIES:
        capability = 'success_rate'
    profiles = load_profiles()
    row = profiles.get(aid) or ensure_profile(aid)
    # reload after ensure
    profiles = load_profiles()
    row = profiles.setdefault(aid, {'capabilities': _empty_cap(), 'sessions': {'active': 0, 'max_seen': 0}})
    caps = row.setdefault('capabilities', _empty_cap())
    cell = caps.setdefault(capability, {'ok': 0, 'fail': 0, 'latency_ms_sum': 0, 'n_latency': 0})
    cell['ok' if ok else 'fail'] += 1
    if latency_ms is not None:
        cell['latency_ms_sum'] = cell.get('latency_ms_sum', 0) + float(latency_ms)
        cell['n_latency'] = cell.get('n_latency', 0) + 1
    # 同步汇总成功率
    sc = caps.setdefault('success_rate', {'ok': 0, 'fail': 0, 'latency_ms_sum': 0, 'n_latency': 0})
    sc['ok' if ok else 'fail'] += 1
    row['prior_only'] = False
    profiles[aid] = row
    save_profiles(profiles)


def capability_score(aid: str, capability: str) -> tuple[float, int, bool]:
    """返回 (score 0..1, samples, used_prior)。"""
    profiles = load_profiles()
    row = profiles.get(aid) or {}
    cell = (row.get('capabilities') or {}).get(capability) or {}
    ok, fail = cell.get('ok', 0), cell.get('fail', 0)
    total = ok + fail
    empirical = (ok / total) if total else None
    prior = (PRIORS.get(aid) or {}).get(capability, 0.5)
    if empirical is None:
        return prior, 0, True
    # 样本少时混合先验，避免过早淘汰
    w = min(1.0, total / 8.0)
    return w * empirical + (1 - w) * prior, total, False


def score_for_task(aid: str, task_type: str) -> dict:
    weights = TASK_TYPE_WEIGHTS.get(task_type) or TASK_TYPE_WEIGHTS['general']
    total_w = sum(weights.values()) or 1.0
    acc = 0.0
    samples = 0
    any_prior = False
    detail = {}
    for cap, w in weights.items():
        s, n, used_prior = capability_score(aid, cap)
        acc += s * w
        samples += n
        any_prior = any_prior or used_prior
        detail[cap] = {'score': round(s, 3), 'n': n, 'prior': used_prior}
    # speed 加成：有延迟样本则偏好更快
    speed_s, speed_n, _ = capability_score(aid, 'speed')
    if speed_n:
        acc += 0.15 * speed_s * total_w / total_w
    return {
        'aid': aid,
        'task_type': task_type,
        'score': round(acc / total_w, 4),
        'samples': samples,
        'mixed_prior': any_prior,
        'detail': detail,
    }


def session_budget(gate: dict | None = None) -> int:
    """同一 AI 可并行隔离会话数上限：受 gate.parallelism 约束，且不超过 3。"""
    if gate is None:
        try:
            import resources
            gate = resources.gate()
        except Exception:  # noqa: BLE001
            gate = {'parallelism': 1}
    p = int(gate.get('parallelism') or 1)
    if not gate.get('allow_new_tasks', True):
        return 0
    return max(0, min(3, p))


def match_ais(task_type: str, usable: list[str], *, gate: dict | None = None,
              collaboration: str = 'single') -> dict:
    """按任务类型排序 AI；collaboration=pipeline|compete|review 时返回多席位。"""
    budget = session_budget(gate)
    ranked = [score_for_task(aid, task_type) for aid in usable]
    ranked.sort(key=lambda r: (r['score'], r['samples']), reverse=True)
    slots = 1
    if collaboration == 'pipeline':
        slots = min(3, max(1, budget))
    elif collaboration in ('compete', 'review', 'cross'):
        slots = min(2, max(1, budget))
    chosen = [r['aid'] for r in ranked[:slots] if budget > 0]
    return {
        'task_type': task_type,
        'budget': budget,
        'collaboration': collaboration,
        'chosen': chosen,
        'primary': chosen[0] if chosen else None,
        'ranked': ranked,
        'note': 'sessions_capped_by_gate' if budget < 3 else 'ok',
    }


def profiles_snapshot() -> dict:
    out = {}
    for aid in ('cursor', 'codex', 'deepseek'):
        ensure_profile(aid)
        caps = {}
        for c in CAPABILITIES:
            s, n, prior = capability_score(aid, c)
            caps[c] = {'score': round(s, 3), 'n': n, 'prior': prior}
        out[aid] = caps
    return {'schema': 'veltrix.aos.ai_profiles/v1', 'ais': out, 'session_budget': session_budget()}


if __name__ == '__main__':
    import sys
    print(json.dumps(profiles_snapshot(), ensure_ascii=False, indent=2))
    if len(sys.argv) > 1:
        print(json.dumps(match_ais(classify_task(sys.argv[1]), ['cursor', 'codex', 'deepseek']),
                         ensure_ascii=False, indent=2))
