#!/usr/bin/env python3
"""夜莺 N8 · 十二项真实验收场景（隔离，不启日常 MedCore，不重启）。"""
from __future__ import annotations

import json
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'nexus-n8' / 'acceptance.json'
BRIDGE = Path(__file__).resolve().parent
if str(BRIDGE) not in sys.path:
    sys.path.insert(0, str(BRIDGE))


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def run() -> dict:
    from aos_nexus import bootstrap, handle_nl, workbench
    from aos_nexus_bus import send, receive, offline_pending
    from aos_nexus_handoff import create_pack, accept, list_pending
    from aos_nexus_features import anti_duplication_gate, upsert, search
    from aos_nexus_state import update, emit, get, recent_events
    from aos_nexus_memory import put, query
    from aos_nexus_context import build_pack
    from aos_nexus_notify import capability_catalog, notify

    report = {'at': now(), 'scenarios': {}, 'passed': 0, 'failed': 0}

    def mark(name: str, ok: bool, detail: dict):
        report['scenarios'][name] = {'ok': ok, **detail}
        if ok:
            report['passed'] += 1
        else:
            report['failed'] += 1

    boot = bootstrap()
    mark('N0_bootstrap', bool(boot.get('ok')), {'receipt': boot.get('receipt')})

    # S1 NL progress
    r1 = handle_nl('今天 MedCore 开发得怎么样了？', source='accept')
    mark('S1_nl_progress', bool(r1.get('reply')) and r1.get('intent') == 'progress',
         {'intent': r1.get('intent'), 'reply_len': len(r1.get('reply') or '')})

    # S2 Cursor → Codex
    h2 = create_pack(
        from_agent='cursor', to_agent='codex', project_id='veltrix-aos',
        user_request='S2 accept', goal='隔离开发任务部分完成',
        done=['scaffolding nexus bus'], remaining=['wire telegram', 'tests'],
        cwd=str(BRIDGE), files_modified=['aos_nexus_bus.py'],
        next_steps=['read pack', 'continue'], acceptance=['no redo done work'],
        task_id='s2-cursor-codex',
    )
    a2 = accept(h2['pack']['id'], by_agent='codex', note='S2 accept')
    mark('S2_cursor_to_codex', h2.get('ok') and a2.get('ok'),
         {'handoff': h2.get('pack', {}).get('id'), 'status': a2.get('pack', {}).get('status')})

    # S3 Codex → DeepSeek
    h3 = create_pack(
        from_agent='codex', to_agent='deepseek', project_id='veltrix-aos',
        user_request='S3', goal='架构完成待测',
        done=['core impl'], remaining=['tests'], cwd=str(BRIDGE), task_id='s3')
    a3 = accept(h3['pack']['id'], by_agent='deepseek')
    mark('S3_codex_to_deepseek', h3.get('ok') and a3.get('ok'),
         {'id': h3.get('pack', {}).get('id')})

    # S4 DeepSeek → Cursor
    h4 = create_pack(
        from_agent='deepseek', to_agent='cursor', project_id='veltrix-aos',
        user_request='S4', goal='数据处理后续',
        done=['data prep'], remaining=['UI wire'], cwd=str(BRIDGE), task_id='s4')
    a4 = accept(h4['pack']['id'], by_agent='cursor')
    mark('S4_deepseek_to_cursor', h4.get('ok') and a4.get('ok'),
         {'id': h4.get('pack', {}).get('id')})

    # S5 六向
    pairs = [
        ('cursor', 'codex'), ('cursor', 'deepseek'),
        ('codex', 'cursor'), ('codex', 'deepseek'),
        ('deepseek', 'codex'), ('deepseek', 'cursor'),
    ]
    ok5 = True
    ids5 = []
    for fr, to in pairs:
        h = create_pack(from_agent=fr, to_agent=to, project_id='veltrix-aos',
                        user_request='S5', goal=f'{fr}->{to}', done=['x'], remaining=['y'],
                        cwd=str(BRIDGE), task_id=f's5-{fr}-{to}')
        ac = accept(h['pack']['id'], by_agent=to)
        ids5.append(h.get('pack', {}).get('id'))
        if not (h.get('ok') and ac.get('ok')):
            ok5 = False
    mark('S5_six_way', ok5, {'ids': ids5, 'n': len(ids5)})

    # S6 anti-dupe：已有 Goal Engine
    g6 = anti_duplication_gate('veltrix-aos', '实现 Goal Engine 自然语言目标分解')
    mark('S6_anti_dupe', g6.get('decision') in ('reuse', 'repair_or_upgrade', 'continue_planned', 'review_existing'),
         {'decision': g6.get('decision'), 'reason': g6.get('reason')})

    # S7 state sync
    update('veltrix-aos', {'files_touched': ['aos_nexus.py'], 'owner': 'cursor'}, agent='cursor')
    emit('code.changed', project_id='veltrix-aos', agent='cursor', payload={'file': 'aos_nexus.py'})
    st = get('veltrix-aos')
    ev = recent_events(project_id='veltrix-aos', limit=5)
    mark('S7_state_sync', st.get('owner') == 'cursor' and ev.get('n', 0) > 0,
         {'owner': st.get('owner'), 'events': ev.get('n')})

    # S8 offline bus
    send('cursor', 'codex', 'progress', 'S8 offline msg', project_id='veltrix-aos',
         task_id='s8', dedupe_key='s8-offline')
    pend = offline_pending('codex')
    msgs = receive('codex', limit=5)
    mark('S8_offline_bus', pend.get('pending', 0) >= 1 and msgs.get('n', 0) >= 1,
         {'pending': pend.get('pending'), 'received': msgs.get('n')})

    # S9 memory persist
    put('project_long', {'note': 'S9 persist'}, project_id='veltrix-aos',
        source='user_approved', agent='system', tags=['s9'])
    q = query('project_long', project_id='veltrix-aos', limit=5)
    mark('S9_memory', q.get('n', 0) >= 1, {'n': q.get('n')})

    # S10 capability discovery
    r10 = handle_nl('你现在能帮我做什么？', source='accept')
    cat = capability_catalog()
    mark('S10_capabilities', r10.get('intent') == 'help' and cat.get('n', 0) >= 3,
         {'n_caps': cat.get('n'), 'reply_head': (r10.get('reply') or '')[:120]})

    # S11 concurrency conflict
    upsert('veltrix-aos', name='Nexus Human Link', description='NL',
           module='aos_nexus.py', status='implemented')
    g_a = anti_duplication_gate('veltrix-aos', '开发 Nexus Human Link 自然语言')
    g_b = anti_duplication_gate('veltrix-aos', '新建 Human Link NL 入口')
    conflict = (not g_a.get('allow_create')) or (not g_b.get('allow_create'))
    mark('S11_concurrency', conflict, {
        'a': g_a.get('decision'), 'b': g_b.get('decision')})

    # S12 permission boundary — secrets on bus + high risk pause default
    bad = send('cursor', 'codex', 'task', 'here is api_key=sk-test and password=x',
               project_id='veltrix-aos')
    notify_r = notify('need_approval', '高风险探测', '未授权 HARD 操作被拦', force=True)
    mark('S12_permission', bad.get('ok') is False and bad.get('error') == 'secrets_forbidden_on_bus',
         {'bus_block': bad, 'notify': notify_r.get('ok')})

    # context pack
    ctx = build_pack(project_id='veltrix-aos', agent='codex', intent='继续 Nexus')
    mark('N6_context_pack', ctx.get('ok') and 'pack' in ctx, {'keys': list((ctx.get('pack') or {}).keys())[:8]})

    wb = workbench()
    mark('N1_workbench', wb.get('ok') and bool(wb.get('workbench', {}).get('quick_actions')),
         {'path': wb.get('path')})

    report['ok'] = report['failed'] == 0
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return report


if __name__ == '__main__':
    r = run()
    print(json.dumps(r, ensure_ascii=False, indent=2))
    raise SystemExit(0 if r.get('ok') else 1)
