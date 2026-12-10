#!/usr/bin/env python3
"""VELTRIX Cost Director（可观测部分）——只统计真实可获取数据，禁止伪造美元/Token。

来源：resources.ai_usage / usage_by_day；ai_hub 任务状态。
额度未知 → status=unknown。
"""
from __future__ import annotations

import argparse
import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
BUDGET_FILE = ROOT / 'aos' / 'cost' / 'budgets.json'


def now():
    return datetime.now(timezone.utc).isoformat()


def _load_budgets():
    if BUDGET_FILE.is_file():
        try:
            return json.loads(BUDGET_FILE.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {
        'daily_call_limit': None,   # None = unknown / unset
        'monthly_call_limit': None,
        'per_task_call_limit': 20,
        'note': '仅调用次数预算；美元与 Token 未接通官方用量 API 前保持 unknown',
    }


def save_budgets(doc):
    BUDGET_FILE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    BUDGET_FILE.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')


def snapshot():
    import resources
    usage = resources.ai_usage()
    by_day = resources.usage_by_day(7)
    budgets = _load_budgets()
    # today key
    today = datetime.now(timezone.utc).strftime('%Y-%m-%d')
    today_counts = (by_day.get('by_day') or {}).get(today) or {}
    daily_total = sum(today_counts.values()) if today_counts else 0
    daily_limit = budgets.get('daily_call_limit')
    over = False
    if isinstance(daily_limit, int) and daily_limit >= 0:
        over = daily_total >= daily_limit
    return {
        'at': now(),
        'calls': {
            'sample_window': usage,
            'by_day_7': by_day,
            'today': today_counts,
            'today_total': daily_total,
        },
        'money_usd': 'unknown',
        'tokens': 'unknown',
        'cache_hit_rate': 'unknown',
        'subscription_quota': 'unknown',
        'budgets': budgets,
        'over_daily_call_budget': over,
        'policy': '超预算时暂停新 AI 任务；不得伪造费用数字',
    }


def gate_ai_task() -> dict:
    snap = snapshot()
    if snap.get('over_daily_call_budget'):
        return {'allow': False, 'reason': '已达每日调用次数预算', 'snapshot': snap}
    return {'allow': True, 'reason': '未超可观测调用预算（费用仍 unknown）', 'snapshot': {
        'today_total': snap['calls']['today_total'],
        'daily_call_limit': snap['budgets'].get('daily_call_limit'),
        'money_usd': 'unknown',
    }}


def main(argv=None):
    parser = argparse.ArgumentParser(description='AOS Cost Director')
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('snapshot')
    sub.add_parser('gate')
    s = sub.add_parser('set-budget')
    s.add_argument('--daily-calls', type=int)
    s.add_argument('--monthly-calls', type=int)
    s.add_argument('--per-task-calls', type=int)
    a = parser.parse_args(argv)
    if a.action == 'snapshot':
        print(json.dumps(snapshot(), ensure_ascii=False, indent=2))
    elif a.action == 'gate':
        print(json.dumps(gate_ai_task(), ensure_ascii=False, indent=2))
    elif a.action == 'set-budget':
        doc = _load_budgets()
        if a.daily_calls is not None:
            doc['daily_call_limit'] = a.daily_calls
        if a.monthly_calls is not None:
            doc['monthly_call_limit'] = a.monthly_calls
        if a.per_task_calls is not None:
            doc['per_task_call_limit'] = a.per_task_calls
        save_budgets(doc)
        print(json.dumps(doc, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
