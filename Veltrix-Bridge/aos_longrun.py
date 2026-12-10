#!/usr/bin/env python3
"""夜行 E10 · 长期运行与生产力验收。

7 天 / 30 天 / 长期评估。主指标=真实工作成果，不以 AI 调用次数、Token、VM 在线数为成功主指标。
"""
from __future__ import annotations

import json
import re
from collections import Counter, defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
AOS = ROOT / 'aos'
GOALS = AOS / 'goals'
RECEIPTS = AOS / 'receipts'
METRICS = AOS / 'metrics'
REPORTS = AOS / 'reports'

# 主成功指标（强制排序）；虚荣指标仅作旁注
PRIMARY_KEYS = (
    'effective_tasks_completed',
    'independent_acceptance_pass_rate',
    'user_steps_saved_est',
    'avg_task_seconds',
    'auto_takeover_success_rate',
    'repeat_task_reduction_ratio',
    'fault_recovery_ok_rate',
    'high_risk_approval_accuracy',
    'data_integrity_ok',
    'system_stability_score',
    'node_util_efficiency',
)
VANITY_KEYS = ('ai_call_count', 'token_estimate', 'vm_online_count')


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def _parse_ts(s: str | None) -> datetime | None:
    if not s:
        return None
    try:
        return datetime.fromisoformat(s.replace('Z', '+00:00'))
    except ValueError:
        return None


def _within(ts: datetime | None, since: datetime | None) -> bool:
    if since is None:
        return True
    if ts is None:
        return False
    return ts >= since


def load_goals() -> list[dict]:
    rows = []
    if not GOALS.is_dir():
        return rows
    for p in GOALS.glob('*.json'):
        if p.name == 'learning.json':
            continue
        try:
            d = json.loads(p.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            continue
        if isinstance(d, dict) and d.get('id'):
            rows.append(d)
    return rows


def load_approvals() -> list[dict]:
    rows = []
    ap = GOALS / 'approvals'
    if not ap.is_dir():
        return rows
    for p in ap.glob('*.json'):
        try:
            rows.append(json.loads(p.read_text(encoding='utf-8')))
        except (OSError, ValueError):
            continue
    return rows


def nightwalk_waves() -> dict:
    waves = {}
    for i in range(0, 11):
        b = RECEIPTS / f'nightwalk-e{i}' / 'bundle.json'
        if b.is_file():
            try:
                waves[f'E{i}'] = json.loads(b.read_text(encoding='utf-8'))
            except (OSError, ValueError):
                waves[f'E{i}'] = {'ok': None, 'path': str(b)}
    return waves


def collect(window_days: int | None = None) -> dict:
    """收集窗口内真实目标/审批/节点/经验数据。window_days=None → 长期。"""
    since = None
    if window_days is not None:
        since = datetime.now(timezone.utc) - timedelta(days=window_days)

    goals = load_goals()
    filtered = []
    for g in goals:
        ts = _parse_ts(g.get('updated_at') or g.get('created_at') or g.get('finished_at'))
        if _within(ts, since):
            filtered.append(g)

    status_c = Counter((g.get('status') or 'unknown') for g in filtered)
    completed = [g for g in filtered if g.get('status') == 'completed']
    failed = [g for g in filtered if g.get('status') in ('failed', 'error')]
    awaiting = [g for g in filtered if g.get('status') in ('awaiting_approval',)]
    auto = [g for g in filtered if (g.get('risk') or {}).get('decision') == 'auto']
    auto_ok = [g for g in auto if g.get('status') == 'completed']

    # 有效任务：completed 且非空 objective
    effective = [
        g for g in completed
        if len((g.get('objective') or '').strip()) >= 4
        and not re.search(r'^test$|^ping$', (g.get('objective') or ''), re.I)
    ]

    # 时长
    durations = []
    for g in completed:
        t0 = _parse_ts(g.get('created_at'))
        t1 = _parse_ts(g.get('updated_at') or g.get('finished_at'))
        if t0 and t1 and t1 >= t0:
            durations.append((t1 - t0).total_seconds())

    # 重复任务：objective 归一化指纹
    fps = Counter()
    for g in filtered:
        obj = re.sub(r'\s+', ' ', (g.get('objective') or '').strip().lower())[:80]
        if obj:
            fps[obj] += 1
    unique = len(fps)
    total_obj = sum(fps.values()) or 1
    repeat_ratio = 1.0 - (unique / total_obj)
    # reduction：相对「若全重复」——用 unique/total 作为多样性；reduction = 1 - repeat
    reduction_ratio = round(unique / total_obj, 4)

    # 故障恢复：failed 后同指纹 completed
    recovered = 0
    fail_fps = set()
    for g in failed:
        obj = re.sub(r'\s+', ' ', (g.get('objective') or '').strip().lower())[:80]
        fail_fps.add(obj)
    for g in completed:
        obj = re.sub(r'\s+', ' ', (g.get('objective') or '').strip().lower())[:80]
        if obj in fail_fps:
            recovered += 1
    fault_recovery = round(recovered / max(1, len(fail_fps)), 4) if fail_fps else 1.0

    # 高风险审批
    approvals = load_approvals()
    ap_f = []
    for a in approvals:
        ts = _parse_ts(a.get('at') or a.get('created_at') or a.get('decided_at'))
        if _within(ts, since):
            ap_f.append(a)
    ap_decided = [a for a in ap_f if a.get('status') in ('approved', 'rejected', 'used', 'consumed')]
    # 准确性代理：approved 后对应 goal 未立即 failed；无链路则记 unknown
    ap_ok = 0
    for a in ap_decided:
        st = a.get('status')
        if st in ('approved', 'used', 'consumed'):
            gid = a.get('goal_id')
            g = next((x for x in goals if x.get('id') == gid), None)
            if g and g.get('status') == 'failed':
                continue
            ap_ok += 1
        elif st == 'rejected':
            ap_ok += 1  # 拒绝也算正确决策路径
    ap_acc = round(ap_ok / max(1, len(ap_decided)), 4) if ap_decided else None

    # 节点效率（瞬时快照，非主成功指标）
    node_online = None
    try:
        import aos_goal
        pool = aos_goal.pool_snapshot()
        nodes = pool.get('nodes') or []
        online = sum(1 for n in nodes if n.get('online'))
        node_online = online
        node_eff = round(online / max(1, len(nodes)), 4)
    except Exception:  # noqa: BLE001
        node_eff = None

    # 经验库
    exp_ok = exp_fail = 0
    try:
        import aos_experience
        snap = aos_experience.snapshot()
        exp_ok = len(snap.get('success') or [])
        exp_fail = len(snap.get('failure') or [])
    except Exception:  # noqa: BLE001
        pass

    # AI 费用旁注（非主指标）
    cost_note = {'status': 'unknown'}
    try:
        import aos_cost
        cost_note = aos_cost.snapshot()
    except Exception as exc:  # noqa: BLE001
        cost_note = {'status': 'error', 'error': str(exc)[:120]}

    # 用户步骤节省估计：每个 auto completed goal ≈ 节省 5 步人工（保守启发式，标注为 est）
    steps_saved = len(auto_ok) * 5

    # 独立验收：nightwalk bundles ok + goal completed
    waves = nightwalk_waves()
    wave_ok = sum(1 for v in waves.values() if isinstance(v, dict) and v.get('ok') is True)
    wave_n = len(waves)
    accept_rate = round(
        (len(effective) + wave_ok) / max(1, len(filtered) + wave_n), 4
    )

    # 数据完整性：goals 可读 + registry 存在
    data_ok = GOALS.is_dir() and (AOS / 'projects' / 'registry.json').is_file()

    # 稳定性：completed/(completed+failed)
    stability = round(len(completed) / max(1, len(completed) + len(failed)), 4)

    primary = {
        'effective_tasks_completed': len(effective),
        'independent_acceptance_pass_rate': accept_rate,
        'user_steps_saved_est': steps_saved,
        'avg_task_seconds': round(sum(durations) / len(durations), 2) if durations else None,
        'auto_takeover_success_rate': round(len(auto_ok) / max(1, len(auto)), 4),
        'repeat_task_reduction_ratio': reduction_ratio,
        'fault_recovery_ok_rate': fault_recovery,
        'high_risk_approval_accuracy': ap_acc,
        'data_integrity_ok': data_ok,
        'system_stability_score': stability,
        'node_util_efficiency': node_eff,
    }
    vanity = {
        'ai_call_count': (cost_note.get('calls') or {}).get('today_total'),
        'token_estimate': 'unknown',
        'vm_online_count': node_online,
        'note': '旁注指标，不作为主要成功标准',
    }

    return {
        'window_days': window_days,
        'since': since.isoformat() if since else None,
        'at': now(),
        'goals_n': len(filtered),
        'status_counts': dict(status_c),
        'primary': primary,
        'vanity_side': vanity,
        'experience': {'success_n': exp_ok, 'failure_n': exp_fail},
        'approvals_n': len(ap_f),
        'nightwalk_waves_ok': wave_ok,
        'nightwalk_waves_n': wave_n,
        'cost_side': {
            'status': cost_note.get('status') if isinstance(cost_note, dict) else 'unknown',
            'today_total_calls': vanity['ai_call_count'],
        },
    }


def scorecard() -> dict:
    """7d / 30d / long 三窗评分卡。"""
    w7 = collect(7)
    w30 = collect(30)
    wlong = collect(None)
    waves = nightwalk_waves()
    e_ok = {k: (v.get('ok') if isinstance(v, dict) else None) for k, v in waves.items()}

    # 综合生产力分（仅用 primary）：加权
    def _score(p: dict) -> float:
        s = 0.0
        s += min(40.0, float(p.get('effective_tasks_completed') or 0) * 2)
        s += float(p.get('independent_acceptance_pass_rate') or 0) * 20
        s += float(p.get('auto_takeover_success_rate') or 0) * 15
        s += float(p.get('system_stability_score') or 0) * 15
        s += (10.0 if p.get('data_integrity_ok') else 0.0)
        s += float(p.get('fault_recovery_ok_rate') or 0) * 10
        return round(min(100.0, s), 2)

    card = {
        'schema': 'veltrix.aos.longrun.scorecard/v1',
        'at': now(),
        'policy': {
            'primary_keys': list(PRIMARY_KEYS),
            'vanity_not_primary': list(VANITY_KEYS),
            'note': '以真实工作成果衡量；AI 次数/Token/VM 在线数不作主成功指标',
        },
        'windows': {
            '7d': {**w7, 'productivity_score': _score(w7['primary'])},
            '30d': {**w30, 'productivity_score': _score(w30['primary'])},
            'long': {**wlong, 'productivity_score': _score(wlong['primary'])},
        },
        'nightwalk': {
            'waves': e_ok,
            'completed_waves': sum(1 for v in e_ok.values() if v is True),
            'total_tracked': len(e_ok),
        },
        'baseline_note': 'E10 建立评估机制并输出基线；满 7/30 天后再对比趋势',
        'touched_hard_risk': False,
    }
    _write(METRICS / 'scorecard-latest.json', card)
    _write(METRICS / f"scorecard-{datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S')}.json", card)
    return card


def render_report(card: dict | None = None) -> Path:
    card = card or scorecard()
    path = REPORTS / 'LONGRUN-E10.md'
    w7 = card['windows']['7d']
    w30 = card['windows']['30d']
    wl = card['windows']['long']
    lines = [
        '# 长期运行与生产力验收 · E10',
        '',
        f"更新：{card.get('at')}",
        '',
        '## 纪律',
        '- 主指标：有效完成任务、验收通过率、步骤节省、时长、自动接管、重复下降、故障恢复、审批准确性、完整性、稳定性',
        '- **不作主成功指标**：AI 调用次数、Token、VM 在线数（仅旁注）',
        '',
        '## 评分（生产力分，非虚荣指标）',
        f"- 7d: **{w7.get('productivity_score')}** / 100 · goals={w7.get('goals_n')}",
        f"- 30d: **{w30.get('productivity_score')}** / 100 · goals={w30.get('goals_n')}",
        f"- long: **{wl.get('productivity_score')}** / 100 · goals={wl.get('goals_n')}",
        '',
        '## 主指标（长期窗）',
    ]
    for k in PRIMARY_KEYS:
        lines.append(f"- `{k}`: {(wl.get('primary') or {}).get(k)}")
    lines += [
        '',
        '## 旁注（非主成功）',
        f"- AI 今日调用: {(wl.get('vanity_side') or {}).get('ai_call_count')}",
        f"- VM 在线: {(wl.get('vanity_side') or {}).get('vm_online_count')}",
        f"- Token: {(wl.get('vanity_side') or {}).get('token_estimate')}",
        '',
        '## 夜行波次',
        f"- 完成: {card['nightwalk']['completed_waves']} / {card['nightwalk']['total_tracked']}",
        f"- 明细: {json.dumps(card['nightwalk']['waves'], ensure_ascii=False)}",
        '',
        '## 基线说明',
        card.get('baseline_note') or '',
        '',
        '收据：`aos/metrics/scorecard-latest.json`',
        '',
    ]
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    path.write_text('\n'.join(lines), encoding='utf-8')
    return path


if __name__ == '__main__':
    import argparse
    p = argparse.ArgumentParser(description='VELTRIX long-run productivity (E10)')
    p.add_argument('action', choices=['scorecard', 'collect', 'report'], nargs='?', default='scorecard')
    p.add_argument('--days', type=int, default=None)
    args = p.parse_args()
    if args.action == 'collect':
        print(json.dumps(collect(args.days), ensure_ascii=False, indent=2))
    elif args.action == 'report':
        card = scorecard()
        path = render_report(card)
        print(json.dumps({'report': str(path), 'scores': {k: v.get('productivity_score') for k, v in card['windows'].items()}}, ensure_ascii=False, indent=2))
    else:
        print(json.dumps(scorecard(), ensure_ascii=False, indent=2))
