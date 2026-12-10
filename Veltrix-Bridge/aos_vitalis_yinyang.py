#!/usr/bin/env python3
"""VITALIS V10 · 阴阳平衡：阳=主动研发；阴=整理维护；无高价值任务可休眠。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STATE = ROOT / 'aos' / 'vitalis' / 'yinyang.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def decide() -> dict:
    mode = 'yang'
    reasons = []
    try:
        import resources
        p = resources.pressure(sample_pageouts=False)
        if p.get('level') == 'critical':
            mode = 'yin'
            reasons.append('host_critical')
        elif p.get('level') == 'warn':
            mode = 'yin'
            reasons.append('host_warn')
    except Exception as e:
        reasons.append('pressure_error:' + str(e)[:60])
    try:
        from aos_liberty_freedom import get_level, caps
        if get_level() == 'F0' or caps().get('paused'):
            mode = 'sleep'
            reasons.append('freedom_paused')
        elif get_level() in ('F1',):
            mode = 'yin'
            reasons.append('freedom_observe_only')
    except Exception:
        pass
    # 无高价值待办 → 允许休眠（不伪造任务）
    high_value = False
    try:
        from aos_sentinel_pool import list_tasks, top_auto_executable
        autos = top_auto_executable(limit=3)
        if autos:
            high_value = True
        await_u = list_tasks(status='await_user', limit=5).get('tasks') or []
        if await_u:
            high_value = True  # 有待批也不应假休眠误导；保持 yin 整理
            if mode == 'yang':
                mode = 'yin'
                reasons.append('await_user_present')
    except Exception:
        pass
    if not high_value and mode == 'yang':
        mode = 'sleep'
        reasons.append('no_high_value_work')
    doc = {
        'schema': 'veltrix.vitalis.yinyang/v1',
        'at': now(),
        'mode': mode,
        'reasons': reasons,
        'high_value_work': high_value,
        'policy': {
            'nodes_need_not_all_run': True,
            'no_bypass_memory_swap_temp_quota': True,
        },
    }
    STATE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    STATE.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    try:
        STATE.chmod(0o600)
    except OSError:
        pass
    return doc


def summary_zh() -> str:
    d = decide()
    names = {'yang': '阳·主动研发', 'yin': '阴·整理维护', 'sleep': '休眠·待机'}
    return (
        f"【阴阳】{names.get(d.get('mode'), d.get('mode'))}\n"
        f"· 原因：{', '.join(d.get('reasons') or []) or '—'}\n"
        f"· 高价值待办：{'有' if d.get('high_value_work') else '无（允许休眠，不强行造任务）'}"
    )
