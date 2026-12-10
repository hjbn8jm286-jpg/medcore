#!/usr/bin/env python3
"""VELTRIX SENTINEL 门面 · 主动感知 / 自主行动 / 持续决策。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def bootstrap() -> dict:
    from aos_sentinel_goals import seed_user_stated
    from aos_sentinel_cycle import set_mode, budget, load_state
    from aos_nexus_features import upsert
    goals = seed_user_stated()
    budget()
    set_mode('suggest')  # safe default: discover+suggest, limited auto
    for name, desc, mod in [
        ('SENTINEL Discovery', '主动任务发现', 'aos_sentinel_discover.py'),
        ('SENTINEL Pool', '候选任务池与价值评分', 'aos_sentinel_pool.py'),
        ('SENTINEL Cycle', '自主工作周期与模式', 'aos_sentinel_cycle.py'),
        ('SENTINEL Reports', 'Telegram 主动汇报', 'aos_sentinel_report.py'),
    ]:
        upsert('veltrix-aos', name=name, description=desc, module=mod,
               files=[mod], status='implemented', requirement_source='SENTINEL')
    return {'ok': True, 'goals': goals.get('n'), 'state': load_state()}


def handle_nl(text: str, *, source: str = 'local') -> dict:
    t = (text or '').strip()
    # decision replies first
    try:
        from aos_sentinel_decide import handle_reply
        d = handle_reply(t)
        if d is not None:
            return {'ok': d.get('ok', True), 'intent': 'sentinel_decide', 'reply': d.get('reply'), 'error': d.get('error')}
    except Exception as e:
        pass

    if re.search(r'暂停全部自主|停止自主|sentinel\s*pause', t, re.I):
        from aos_sentinel_cycle import pause
        pause('user')
        return {'ok': True, 'reply': '已暂停 SENTINEL 自主工作。'}

    if re.search(r'恢复自主|sentinel\s*resume', t, re.I):
        from aos_sentinel_cycle import resume
        resume('user')
        return {'ok': True, 'reply': '已恢复 SENTINEL。'}

    if re.search(r'切换.*(待命|观察|建议|维护|研发|全域)|sentinel\s*mode', t, re.I):
        mode_map = {
            '待命': 'standby', '观察': 'observe', '建议': 'suggest',
            '维护': 'maintain', '研发': 'rd', '全域': 'full',
        }
        mode = 'suggest'
        for k, v in mode_map.items():
            if k in t:
                mode = v
                break
        m = re.search(r'mode\s+(\w+)', t, re.I)
        if m and m.group(1) in ('standby', 'observe', 'suggest', 'maintain', 'rd', 'full'):
            mode = m.group(1)
        from aos_sentinel_cycle import set_mode
        r = set_mode(mode)
        return {'ok': r.get('ok'), 'reply': f"SENTINEL 模式 → {mode}"}

    if re.search(r'晨报|晚报|周报', t):
        from aos_sentinel_report import morning_brief, evening_brief, weekly_brief
        if '晨' in t:
            r = morning_brief()
        elif '周' in t:
            r = weekly_brief()
        else:
            r = evening_brief()
        return {'ok': True, 'reply': f"已生成汇报（telegram={r.get('telegram')}）", 'result': r}

    if re.search(r'跑一轮|执行周期|sentinel\s*cycle|主动巡检', t, re.I):
        from aos_sentinel_cycle import run_cycle
        r = run_cycle(trigger='user')
        return {'ok': True, 'reply': _fmt_cycle(r), 'result': r}

    if re.search(r'自主任务|候选任务|发现了什么', t):
        from aos_sentinel_pool import list_tasks
        tasks = list_tasks(limit=8).get('tasks') or []
        lines = ['SENTINEL 候选任务：']
        for tsk in tasks:
            lines.append(f"· [{tsk.get('status')}] {tsk.get('id')} {(tsk.get('title') or '')[:60]} net={(tsk.get('score') or {}).get('net')}")
        if len(lines) == 1:
            lines.append('（空）可说「主动巡检」跑一轮')
        return {'ok': True, 'reply': '\n'.join(lines)}

    # default: run observe-level discovery summary without heavy exec
    from aos_sentinel_discover import discover
    from aos_sentinel_opportunity import identify
    d = discover()
    o = identify(d.get('findings'))
    return {
        'ok': True,
        'reply': (
            f"主动发现 {d.get('n')} 项，机会 {o.get('n')} 项。\n"
            f"说「主动巡检」进入完整周期；说「暂停全部自主」可停止。"
        ),
        'findings': (d.get('findings') or [])[:5],
    }


def _fmt_cycle(r: dict) -> str:
    if r.get('skipped'):
        return f"周期跳过：{r.get('reason')}"
    lines = [
        f"SENTINEL 周期完成 mode={r.get('mode')}",
        f"发现={(r.get('steps') or {}).get('discover')}",
        f"入库={(r.get('steps') or {}).get('ingest')}",
        f"执行={len(r.get('executed') or [])}",
        f"待批准={len(r.get('await_user') or [])}",
        f"待机={r.get('idle')}",
    ]
    return '\n'.join(lines)


if __name__ == '__main__':
    import sys
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'bootstrap'
    if cmd == 'bootstrap':
        print(json.dumps(bootstrap(), ensure_ascii=False, indent=2))
    elif cmd == 'cycle':
        from aos_sentinel_cycle import run_cycle
        print(json.dumps(run_cycle(trigger='cli'), ensure_ascii=False, indent=2))
    else:
        print(json.dumps(handle_nl(' '.join(sys.argv[1:])), ensure_ascii=False, indent=2))
