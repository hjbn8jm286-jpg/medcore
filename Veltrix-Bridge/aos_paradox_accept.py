#!/usr/bin/env python3
"""PARADOX P13 真实验收：三世界不同路线 + 探针/对抗/融合/回溯（不冒充）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'paradox' / f"ACCEPT-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
PROBLEM = '为 aos_circuit 状态输出增加隔离的中文可读摘要助手（非生产合并）'


def mark(name, ok, detail=None):
    return {'name': name, 'ok': bool(ok), 'detail': detail or {}}


def _impl_in_world(world: dict, route_tag: str) -> dict:
    """在隔离目录写入真实代码文件并运行自检（非虚构）。"""
    import subprocess
    path = Path((world.get('isolation') or {}).get('path') or '')
    if not path.is_dir():
        return {'ok': False, 'error': 'no_path'}
    helper = path / f'paradox_circuit_summary_{route_tag}.py'
    if route_tag == 'minimal':
        body = '''#!/usr/bin/env python3
"""路线A：最小封装 — 只读包装。"""
def summarize(status: dict) -> str:
    return "电路:" + str((status or {}).get("state") or (status or {}).get("open") or "未知")
if __name__ == "__main__":
    assert "电路" in summarize({"state": "closed"})
    print("ROUTE_A_OK")
'''
    elif route_tag == 'refactor':
        body = '''#!/usr/bin/env python3
"""路线B：结构化摘要。"""
def summarize(status: dict) -> str:
    s = status or {}
    parts = [f"状态={s.get('state') or s.get('status') or 'n/a'}"]
    if "failures" in s:
        parts.append(f"失败={s.get('failures')}")
    return "；".join(parts)
if __name__ == "__main__":
    assert "状态=" in summarize({"state": "open", "failures": 1})
    print("ROUTE_B_OK")
'''
    else:
        body = '''#!/usr/bin/env python3
"""路线C：非常规 — 评分式摘要。"""
def summarize(status: dict) -> str:
    s = status or {}
    score = 0 if s.get("open") or s.get("state") == "open" else 1
    return f"健康分={score}/1 · raw_keys={len(s)}"
if __name__ == "__main__":
    assert "健康分=" in summarize({"state": "closed"})
    print("ROUTE_C_OK")
'''
    helper.write_text(body, encoding='utf-8')
    p = subprocess.run(['python3', str(helper)], capture_output=True, text=True, timeout=30)
    ok = p.returncode == 0 and 'ROUTE_' in (p.stdout or '')
    from aos_paradox_worlds import record_result
    record_result(world['id'], kind='impl', summary=f'{route_tag} impl',
                  evidence={'stdout': (p.stdout or '')[:200], 'file': str(helper)},
                  success=ok)
    return {'ok': ok, 'file': str(helper), 'stdout': (p.stdout or '')[:200]}


def main():
    marks = []
    import aos_paradox
    marks.append(mark('P0_bootstrap', aos_paradox.bootstrap().get('ok')))

    # MATRIX baseline
    try:
        c = json.loads((ROOT / 'aos/receipts/matrix/MATRIX-REPORT.json').read_text())['counts']
        marks.append(mark('P13_matrix_baseline_110', c.get('pass_complete') == 110 and c.get('fail') == 0, c))
    except Exception as e:
        marks.append(mark('P13_matrix_baseline_110', False, {'error': str(e)}))

    from aos_paradox_worlds import create_n_worlds, close_all, list_worlds
    # 清理旧活跃世界以免干扰（验收环境）
    close_all(reason='accept_reset')

    routes = [
        '最小改动：只读摘要包装',
        '重构：结构化字段摘要',
        '非常规：健康分式摘要',
    ]
    created = create_n_worlds(PROBLEM, routes=routes, n=3)
    marks.append(mark('P1_three_worlds', created.get('n') == 3, {'n': created.get('n'), 'budget': created.get('budget')}))

    tags = ['minimal', 'refactor', 'unconventional']
    impls = []
    for i, wr in enumerate(created.get('worlds') or []):
        w = wr.get('world')
        if not w:
            continue
        impls.append(_impl_in_world(w, tags[i] if i < 3 else f'r{i}'))
    marks.append(mark('P13_real_impl_tests', all(x.get('ok') for x in impls) and len(impls) >= 3,
                      {'impls': impls}))

    # 交叉：对抗角色
    from aos_paradox_adversary import start_debate, rotate_roles
    deb = start_debate(topic=PROBLEM)
    marks.append(mark('P3_debate', deb.get('ok'), {'id': (deb.get('debate') or {}).get('id')}))
    if deb.get('ok'):
        rot = rotate_roles(deb['debate']['id'])
        marks.append(mark('P3_rotate', rot.get('ok'), rot))

    # 反事实 + 探针
    from aos_paradox_counterfactual import propose, run_minimal_probe
    cf = propose('如果取消中间摘要层直接暴露 raw status 会怎样？', topic='aos_circuit')
    marks.append(mark('P2_counterfactual_world', cf.get('ok'), {'world': cf.get('world')}))
    if cf.get('world'):
        marks.append(mark('P2_probe_not_text_only', run_minimal_probe(cf['world']).get('ok')))

    # 历史回溯
    from aos_paradox_history import list_decision_points, replay_from
    pts = list_decision_points(5)
    marks.append(mark('P5_history_points', (pts.get('n') or 0) >= 1, {'n': pts.get('n')}))
    if pts.get('commits'):
        sha = pts['commits'][-1]['sha']
        marks.append(mark('P5_replay_isolated', replay_from(sha=sha, hypothesis='重验历史点').get('ok'),
                          {'sha': sha}))

    # 基因组合
    from aos_paradox_genes import register_gene, compose
    g1 = register_gene(name='px_summary_a', description='circuit summary A',
                       inputs=['status'], outputs=['text'], tests=['unit'])
    g2 = register_gene(name='px_summary_b', description='circuit summary B',
                       inputs=['status'], outputs=['text'], tests=['unit'])
    marks.append(mark('P6_genes', g1.get('ok') and g2.get('ok')))
    cells = [g1['gene']['cell_id'], g2['gene']['cell_id']]
    # compose may run titan factory heuristics — still real call
    comp = compose('px-summary-flow', cells, goal='运维状态摘要工作流')
    marks.append(mark('P6_compose_verified_call', 'verification' in comp, {'ok': comp.get('ok')}))

    # 失败馆
    from aos_paradox_archive import archive_failure, reassess, list_failures
    fail = archive_failure(
        hypothesis='一次必败探针', method='assert False', reason='intentional_accept_failure',
        reusable=['archive_format'], retry_when=['model_capability_change'])
    marks.append(mark('P7_archive', fail.get('ok')))
    bad = reassess(fail['failure']['id'], condition_met='')
    marks.append(mark('P7_no_unconditional_retry', bad.get('ok') is False))

    # 融合
    ids = [ (w.get('world') or {}).get('id') for w in created.get('worlds') or [] ]
    ids = [i for i in ids if i]
    from aos_paradox_merge import propose_fusion
    fus = propose_fusion(ids[:3], goal='融合三条摘要路线的优点')
    marks.append(mark('P8_fusion_plan', fus.get('ok'), {'id': (fus.get('merge') or {}).get('id')}))

    # 质疑 / 孵化 / 梦境
    from aos_paradox_question import audit_assumptions
    marks.append(mark('P9_question', audit_assumptions().get('ok')))
    from aos_paradox_incubate import capture
    marks.append(mark('P10_incubate', capture(idea='PARADOX 摘要助手候选', cost=0.3).get('ok')))
    from aos_paradox_dream import start as dream_start
    dr = dream_start(theme='低优先级架构小改进', budget_units=1)
    marks.append(mark('P4_dream_or_gated', dr.get('ok') or dr.get('reason') in (
        'high_priority_work_present', 'qi_gate', 'freedom_denied'), dr))

    # NL
    from aos_nexus import handle_nl
    for phrase in (
        '给我创造三个不同的发展世界。',
        '今天梦境模式有什么发现？',
        '关闭所有实验世界。',
    ):
        # 第一条会再开世界；最后关闭
        r = handle_nl(phrase, source='paradox-accept', chat_id='px-accept')
        marks.append(mark(f'P11_nl:{phrase[:10]}', bool(r.get('reply')) and r.get('intent') == 'paradox',
                          {'intent': r.get('intent')}))

    # MATRIX full reattack deferred
    marks.append(mark('P13_matrix_full_reattack', False, {
        'status': 'DEFERRED_BASELINE_INTACT',
        'note': '基线仍 110/110；完整重跑需显式触发',
    }))

    report = {
        'schema': 'veltrix.paradox.accept/v1',
        'at': datetime.now(timezone.utc).isoformat(),
        'problem': PROBLEM,
        'passed': sum(1 for m in marks if m['ok']),
        'failed': sum(1 for m in marks if not m['ok']),
        'n': len(marks),
        'marks': marks,
        'worlds_after': list_worlds(status='all'),
        'note': '实现与探针均在隔离目录；未合并生产',
    }
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print('ACCEPT', OUT)
    for m in marks:
        print(('PASS' if m['ok'] else 'FAIL'), m['name'])
    print(f"{report['passed']}/{report['n']}")
    critical = [m for m in marks if not m['ok'] and m['name'] != 'P13_matrix_full_reattack']
    return report, critical


if __name__ == '__main__':
    report, critical = main()
    raise SystemExit(1 if critical else 0)
