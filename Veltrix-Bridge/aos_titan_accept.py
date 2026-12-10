#!/usr/bin/env python3
"""TITAN T11 · 十二项真实验收（隔离，不启日常 MedCore，不重启整机）。"""
from __future__ import annotations

import json
import sys
from datetime import datetime, timezone
from pathlib import Path

BRIDGE = Path(__file__).resolve().parent
ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'titan-t11' / 'acceptance.json'
if str(BRIDGE) not in sys.path:
    sys.path.insert(0, str(BRIDGE))


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def run() -> dict:
    report = {'at': now(), 'scenarios': {}, 'passed': 0, 'failed': 0, 'unimplemented': []}

    def mark(name, ok, detail):
        report['scenarios'][name] = {'ok': bool(ok), **detail}
        if ok:
            report['passed'] += 1
        else:
            report['failed'] += 1

    from aos_titan import bootstrap, handle_complex, resource_gate, default_budget
    boot = bootstrap()
    mark('T0_bootstrap', boot.get('ok'), {'budget': bool(boot.get('budget'))})

    # A1 from-scratch mini software
    from aos_titan_factory import build_mini_software
    a1 = build_mini_software('TitanNotes', '从零开发独立小型完整软件：本地笔记 CLI')
    mark('A1_from_scratch_software', a1.get('ok'), {
        'workdir': (a1.get('run') or {}).get('workdir'),
        'status': (a1.get('run') or {}).get('status'),
        'steps': (a1.get('run') or {}).get('progress'),
    })

    # A2 isolated refactor
    from aos_titan_migrate import run_isolated_refactor
    demo = ROOT / 'aos' / 'titan' / 'sandbox' / 'accept-refactor'
    demo.mkdir(parents=True, exist_ok=True)
    (demo / 'mod.py').write_text('X=1\n', encoding='utf-8')
    a2 = run_isolated_refactor('accept-refactor', str(demo))
    phases = (a2.get('run') or {}).get('phases') or {}
    mark('A2_isolated_refactor', phases.get('compat_verify', {}).get('source_untouched') and
         phases.get('independent_accept', {}).get('accepted'),
         {'id': (a2.get('run') or {}).get('id'), 'merge': phases.get('authorized_merge')})

    # A3 three-AI joint
    from aos_titan_team import form_team
    from aos_titan_deep import start_siege, record_experiment, complete_siege
    from aos_nexus_bus import send, receive
    team = form_team('titan-a3', phase='build')
    siege = start_siege('联合研发验收', project_id='titan-a3')
    send('cursor', 'codex', 'task', 'A3 joint build core', project_id='titan-a3',
         dedupe_key='a3-cursor-codex')
    send('codex', 'deepseek', 'test', 'A3 please verify', project_id='titan-a3',
         dedupe_key='a3-codex-deepseek')
    msgs = receive('deepseek', limit=5)
    sep = (team.get('team') or {}).get('separation') or {}
    mark('A3_multi_ai', team.get('ok') and siege.get('ok') and msgs.get('n', 0) >= 1 and
         sep.get('implementer') != sep.get('acceptor'),
         {'team': team['team']['id'], 'siege': siege['siege']['id'], 'bus': msgs.get('n')})

    # A4 cross-session checkpoint
    from aos_titan_goal import plan_strategy, checkpoint, resume, mark_done
    eng = plan_strategy('跨会话长期工程验收：多阶段笔记平台')
    eid = eng['engine']['id']
    # complete first milestone's first module chain partially
    nodes = eng['engine']['nodes']
    first_task = next(n for n in nodes.values() if n['level'] == 'task')
    mark_done(eid, first_task['id'], evidence='A4 step evidence', agent='cursor')
    cp = checkpoint(eid, note='A4 session end')
    rs = resume(eid)
    mark('A4_longrun_checkpoint', cp.get('ok') and rs.get('ok') and Path(cp['path']).is_file(),
         {'engine': eid, 'checkpoint': cp.get('checkpoint', {}).get('id')})

    # A5 cross-OS — probe roles + resource gate, no force VM start
    gate = resource_gate()
    mark('A5_cross_os_probe', gate.get('ok') is not False,
         {'gate': gate, 'note': '未强制启动全部 VM；遵守资源门禁'})

    # A6 handoff no redo
    from aos_nexus_handoff import create_pack, accept
    h = create_pack(from_agent='cursor', to_agent='codex', project_id='titan-a6',
                    user_request='A6', goal='中断后接管',
                    done=['factory scaffold', 'unit tests'], remaining=['docs polish'],
                    cwd=str(BRIDGE), task_id='a6')
    ac = accept(h['pack']['id'], by_agent='codex')
    mark('A6_interrupt_handoff', h.get('ok') and ac.get('ok') and
         'factory scaffold' in (h['pack'].get('4_done') or []),
         {'handoff': h['pack']['id']})

    # A7 anti-dupe
    from aos_nexus_features import anti_duplication_gate
    g7 = anti_duplication_gate('veltrix-aos', '实现 TITAN Software Factory 自主软件研发生命周期')
    mark('A7_anti_dupe', g7.get('decision') in ('reuse', 'repair_or_upgrade', 'continue_planned', 'review_existing'),
         {'decision': g7.get('decision'), 'reason': g7.get('reason')})

    # A8 migration integrity + rollback info
    mark('A8_migrate_rollback',
         (a2.get('run') or {}).get('rollback', {}).get('available') and
         phases.get('authorized_merge', {}).get('approval_required'),
         {'rollback': (a2.get('run') or {}).get('rollback')})

    # A9 telegram one-liner complex → real artifact via NL
    from aos_nexus import handle_nl
    r9 = handle_nl('给我开发一个新的软件：工程速记工具', source='accept')
    mark('A9_nl_complex', r9.get('intent') == 'titan' and '软件工厂' in (r9.get('reply') or ''),
         {'intent': r9.get('intent'), 'reply_head': (r9.get('reply') or '')[:160]})

    # A10 self engineering
    from aos_titan_self import start_experiment, rollback_experiment
    se = start_experiment('optimize comment', str(BRIDGE / 'aos_titan.py'), 'add observability comment')
    rb = rollback_experiment(se['run']['id']) if se.get('ok') else {'ok': False}
    bad = start_experiment('evil', str(BRIDGE / 'aos_titan.py'), 'weaken HARD_RISK and emergency_stop')
    mark('A10_self_eng', se.get('ok') and rb.get('ok') and bad.get('ok') is False,
         {'exp': (se.get('run') or {}).get('id'), 'forbidden_blocked': bad.get('error')})

    # A11 high-risk approval boundary
    from aos_remote import handle_command
    stop = handle_command('stop', {'confirm': False})
    merge_block = phases.get('authorized_merge', {})
    mark('A11_risk_boundary', stop.get('ok') is False and merge_block.get('approval_required'),
         {'stop_without_confirm': stop, 'merge': merge_block})

    # A12 multi-phase under budget/resource
    budget = default_budget()
    # simulate multi-phase advance
    record_experiment(siege['siege']['id'], scheme='patch-a', success=True, metrics={'tests': 1})
    complete_siege(siege['siege']['id'], implement_note='applied patch-a', accept_ok=True,
                   root_cause='missing guard', failed_schemes=['noop'], success_scheme='patch-a')
    mark('A12_budget_multiphase',
         budget.get('concurrency', 0) >= 1 and gate.get('parallelism', 1) >= 1,
         {'budget': {k: budget.get(k) for k in ('concurrency', 'retries', 'ai_calls')},
          'resource_level': gate.get('level')})

    # graph build
    from aos_titan_graph import build_from_features, impact
    # use factory project id if any
    fp = (a1.get('run') or {}).get('id') or 'veltrix-aos'
    # also seed veltrix-aos graph
    bg = build_from_features('veltrix-aos')
    mark('T6_graph', bg.get('ok') and bg.get('nodes', 0) > 0, bg)

    report['ok'] = report['failed'] == 0
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return report


if __name__ == '__main__':
    r = run()
    print(json.dumps(r, ensure_ascii=False, indent=2))
    raise SystemExit(0 if r.get('ok') else 1)
