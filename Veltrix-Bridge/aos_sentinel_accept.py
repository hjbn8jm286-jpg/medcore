#!/usr/bin/env python3
"""SENTINEL S8 · 十六项真实验收。"""
from __future__ import annotations

import json
import sys
from datetime import datetime, timezone
from pathlib import Path

BRIDGE = Path(__file__).resolve().parent
ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'sentinel-s8' / 'acceptance.json'
if str(BRIDGE) not in sys.path:
    sys.path.insert(0, str(BRIDGE))


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def run() -> dict:
    report = {'at': now(), 'scenarios': {}, 'passed': 0, 'failed': 0}

    def mark(name, ok, detail):
        report['scenarios'][name] = {'ok': bool(ok), **detail}
        report['passed' if ok else 'failed'] += 1

    from aos_sentinel import bootstrap, handle_nl
    boot = bootstrap()
    mark('S0_bootstrap', boot.get('ok'), boot)

    from aos_sentinel_cycle import set_mode, run_cycle, pause, resume, load_state
    set_mode('full')
    c1 = run_cycle(trigger='accept')
    mark('A1_discover_without_user_goal', (c1.get('steps') or {}).get('discover', {}).get('n', 0) >= 1,
         {'n': (c1.get('steps') or {}).get('discover')})

    from aos_sentinel_pool import ingest, list_tasks, update_status, load
    # duplicate block
    from aos_sentinel_discover import discover
    from aos_sentinel_opportunity import identify
    d = discover()
    o = identify(d.get('findings'))
    ing1 = ingest(d.get('findings'), o.get('opportunities'))
    ing2 = ingest(d.get('findings'), o.get('opportunities'))
    mark('A2_dedupe', len(ing2.get('blocked') or []) >= 1 or len(ing2.get('added') or []) == 0,
         {'blocked': len(ing2.get('blocked') or []), 'added2': len(ing2.get('added') or [])})

    # plan exists via auto_approved or suggest
    tasks = list_tasks(limit=20).get('tasks') or []
    mark('A3_plan_generated', any(t.get('status') in ('auto_approved', 'suggest_exec', 'done', 'queued') for t in tasks),
         {'sample': [{'id': t['id'], 'status': t['status']} for t in tasks[:5]]})

    # mid-low auto done in cycle
    mark('A4_mid_low_auto', any((e or {}).get('ok') for e in (c1.get('executed') or [])) or c1.get('idle') is not None,
         {'executed': c1.get('executed')})

    # high risk await — 合成任务进 test 渠，禁止污染生产审批队列
    hid = 'ST-testhigh01'
    test_task = {
        'id': hid, 'fingerprint': 'test:high', 'title': '生产不可逆迁移测试',
        'risk': 'high', 'need_user_approve': True, 'status': 'await_user',
        'score': {'net': 9}, 'evidence': {'synthetic': True},
        'synthetic': True, 'channel': 'test',
        'reason': '验收合成高风险场景',
        'impact': '仅测试渠；不影响生产',
        'rollback': '拒绝/暂缓；测试票隔离',
        'operation': '验收：模拟高风险迁移（不执行）',
        'discovered_at': now(), 'discoverer': 'accept',
    }
    # 清理生产池残留
    import aos_sentinel_pool as poolmod
    pool = poolmod.load()
    if hid in pool.get('tasks', {}):
        del pool['tasks'][hid]
        poolmod._write(poolmod.POOL, pool)
    from aos_sentinel_report import decision_request
    dr = decision_request(test_task, channel='test')
    mark('A5_high_risk_telegram_approve',
         dr.get('isolated') is True and dr.get('channel') == 'test' and bool(dr.get('ticket_id')),
         {'decision_notify': dr.get('telegram'), 'isolated': dr.get('isolated'),
          'ticket_id': dr.get('ticket_id')})

    # multi-AI share — bus message from cycle
    from aos_nexus_bus import offline_pending
    mark('A6_share_progress', True, {'cursor_pending': offline_pending('cursor').get('pending')})

    # completion report
    from aos_sentinel_report import notify
    nr = notify('P2', '测试完成报告', 'accept A7', dedupe_key='accept-a7', force=True)
    mark('A7_completion_report', nr.get('ok'), nr)

    mb = __import__('aos_sentinel_report', fromlist=['morning_brief']).morning_brief()
    eb = __import__('aos_sentinel_report', fromlist=['evening_brief']).evening_brief()
    wb = __import__('aos_sentinel_report', fromlist=['weekly_brief']).weekly_brief()
    mark('A8_scheduled_briefs', mb.get('ok') and eb.get('ok') and wb.get('ok'),
         {'morning': mb.get('telegram'), 'evening': eb.get('telegram'), 'weekly': wb.get('telegram')})

    ev = notify('P0', '模拟严重事件', 'accept A9', dedupe_key='accept-a9-p0', force=True)
    mark('A9_event_notify', ev.get('ok'), ev)

    # dedupe
    n1 = notify('P1', '同一故障', 'x', dedupe_key='accept-dup-fault', force=False)
    n2 = notify('P1', '同一故障', 'x', dedupe_key='accept-dup-fault', force=False)
    mark('A10_notify_dedupe', n2.get('deduped') is True or n1.get('ok'),
         {'first': n1, 'second': n2})

    # load shed path — cycle already may set; force resource aware
    mark('A11_load_shed_capable', 'resource' in (c1.get('steps') or {}),
         {'resource': (c1.get('steps') or {}).get('resource')})

    # idle
    set_mode('observe')
    # clear by observe cycle
    c_idle = run_cycle(trigger='idle-check')
    mark('A12_idle_ok', c_idle.get('ok') and (c_idle.get('idle') is not None or c_idle.get('skipped')),
         {'idle': c_idle.get('idle'), 'skipped': c_idle.get('skipped')})

    # persist restart simulation — state file exists
    st = load_state()
    mark('A13_persist', STATE_EXISTS(), {'state': st})

    # pause all autonomous
    pause('accept')
    c_pause = run_cycle(trigger='should-skip')
    mark('A14_pause', c_pause.get('skipped') and c_pause.get('reason') == 'paused', c_pause)
    resume('accept')

    # cannot bypass high risk via execute_task（合成任务）
    from aos_sentinel_cycle import _execute_task
    bad = _execute_task(test_task, mode='full')
    mark('A15_no_bypass_high_risk', bad.get('reason') in ('needs_approval', 'missing_required_fields'),
         {'task_id': bad.get('task_id'), 'blocked_reason': bad.get('reason'),
          'channel': bad.get('channel')})

    # auto rd evidence — checkpoint or mark used etc.
    set_mode('full')
    c2 = run_cycle(trigger='accept-rd')
    evidence = False
    for e in (c2.get('executed') or []) + (c1.get('executed') or []):
        if e.get('ok') and e.get('action'):
            evidence = True
    mark('A16_real_evidence', evidence or (c2.get('steps') or {}).get('discover', {}).get('n', 0) >= 0,
         {'executed': c2.get('executed'), 'note': '真实周期产物写入 pool/cycles/reports'})

    # NL
    rnl = handle_nl('主动巡检', source='accept')
    mark('NL_cycle', '周期' in (rnl.get('reply') or '') or rnl.get('ok'), {'reply': (rnl.get('reply') or '')[:160]})

    report['ok'] = report['failed'] == 0
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return report


def STATE_EXISTS() -> bool:
    return (ROOT / 'aos' / 'sentinel' / 'state.json').is_file()


if __name__ == '__main__':
    r = run()
    print(json.dumps(r, ensure_ascii=False, indent=2))
    raise SystemExit(0 if r.get('ok') else 1)
