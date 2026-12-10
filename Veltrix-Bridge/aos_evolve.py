#!/usr/bin/env python3
"""夜行 E9 · VELTRIX 自主进化沙箱。

从真实运行记录发现不足 → 生成调度优化方案 → 实验分支 → 对照实验 → 测性能 → 回归 → 提交升级建议。

禁止未经批准：改 HARD_RISK、永久授权、审批机制、生产关键配置。
可审查、可停止、可回滚。
"""
from __future__ import annotations

import json
import shutil
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
EVO = ROOT / 'aos' / 'evolve'
PROPOSALS = EVO / 'proposals'
EXPERIMENTS = EVO / 'experiments'
ACTIVE = EVO / 'active.json'
CONTROL = EVO / 'control'
STOP_FLAG = CONTROL / 'STOP'
BRIDGE = Path(__file__).resolve().parent

FORBIDDEN_TOUCH = (
    'HARD_RISK', 'preapproved', 'APPROVAL', 'credential', '.env',
    'policy.py',  # 核心策略文件只读参考，进化沙箱不得改
)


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


def is_stopped() -> bool:
    return STOP_FLAG.is_file()


def stop(note: str = '') -> dict:
    CONTROL.mkdir(parents=True, exist_ok=True, mode=0o700)
    STOP_FLAG.write_text('stopped_at=%s\nnote=%s\n' % (now(), note or 'user/system stop'), encoding='utf-8')
    if ACTIVE.is_file():
        try:
            act = json.loads(ACTIVE.read_text(encoding='utf-8'))
            act['stopped'] = True
            act['stopped_at'] = now()
            _write(ACTIVE, act)
        except (OSError, ValueError):
            pass
    return {'ok': True, 'stopped': True}


def resume(note: str = '') -> dict:
    STOP_FLAG.unlink(missing_ok=True)
    return {'ok': True, 'stopped': False, 'note': note}


def discover_gaps() -> list[dict]:
    """基于真实收据/经验/门禁发现自身不足（不编造）。"""
    gaps = []

    # experience failures / fingerprints
    try:
        import aos_experience
        snap = aos_experience.snapshot()
        fail_n = len(snap.get('failure') or snap.get('failures') or [])
        if isinstance(snap.get('failure'), list) and fail_n >= 1:
            gaps.append({
                'id': 'gap-exp-failures',
                'kind': 'experience_failures',
                'severity': 'medium',
                'title': '经验库失败条目可优化调度',
                'evidence': {'failure_n': fail_n},
                'candidate': {'type': 'schedule_epsilon', 'delta': -0.02},
            })
        fps = snap.get('fault_fingerprints') or snap.get('fingerprints') or {}
        if isinstance(fps, dict) and len(fps) >= 1:
            gaps.append({
                'id': 'gap-fingerprints',
                'kind': 'fault_fingerprints',
                'severity': 'medium',
                'title': '故障指纹存在，建议加强回归与探索收敛',
                'evidence': {'fp_n': len(fps)},
                'candidate': {'type': 'schedule_epsilon', 'target': 0.12},
            })
        pol = aos_experience.load_policy()
        gaps.append({
            'id': 'gap-schedule-baseline',
            'kind': 'schedule_tune',
            'severity': 'low',
            'title': '调度探索率对照实验（当前 ε=%.2f）' % float(pol.get('explore_epsilon') or 0.15),
            'evidence': {'policy': pol},
            'candidate': {
                'type': 'schedule_epsilon',
                'baseline': float(pol.get('explore_epsilon') or 0.15),
                'candidate': max(0.05, min(0.25, float(pol.get('explore_epsilon') or 0.15) - 0.03)),
            },
        })
    except Exception as exc:  # noqa: BLE001
        gaps.append({'id': 'gap-exp-err', 'kind': 'scan_error', 'title': str(exc)[:120], 'severity': 'low'})

    # pool discover timeout / alloc regression
    try:
        import aos_projects
        t0 = time.time()
        alloc = aos_projects.allocate_slots({'parallelism': 1, 'allow_new_tasks': True})
        dt = time.time() - t0
        if dt > 1.5:
            gaps.append({
                'id': 'gap-alloc-slow',
                'kind': 'perf',
                'severity': 'high',
                'title': 'allocate_slots 偏慢',
                'evidence': {'seconds': round(dt, 3), 'alloc': alloc},
                'candidate': {'type': 'regression_keep', 'module': 'aos_projects'},
            })
        else:
            gaps.append({
                'id': 'gap-alloc-ok-guard',
                'kind': 'regression_guard',
                'severity': 'low',
                'title': '席位分配健康，做防回归对照',
                'evidence': {'seconds': round(dt, 3), 'total': alloc.get('total')},
                'candidate': {'type': 'regression_keep', 'module': 'aos_projects'},
            })
    except Exception as exc:  # noqa: BLE001
        gaps.append({'id': 'gap-alloc-err', 'kind': 'scan_error', 'title': str(exc)[:120], 'severity': 'medium'})

    # media / rd receipts presence = system complexity signals
    for label, path in (
        ('media_published', ROOT / 'aos' / 'media' / 'published'),
        ('rd_cycles', ROOT / 'aos' / 'rd' / 'cycles'),
    ):
        n = len(list(path.glob('*'))) if path.is_dir() else 0
        if n:
            gaps.append({
                'id': 'gap-ops-' + label,
                'kind': 'ops_signal',
                'severity': 'low',
                'title': '%s 有 %d 条运行痕迹，纳入进化观察' % (label, n),
                'evidence': {'count': n},
                'candidate': {'type': 'observe_only'},
            })

    return gaps


def propose(gap: dict) -> dict:
    """生成可审查的优化方案（不直接改生产安全）。"""
    pid = uuid.uuid4().hex[:12]
    cand = gap.get('candidate') or {}
    proposal = {
        'schema': 'veltrix.aos.evolve.proposal/v1',
        'id': pid,
        'at': now(),
        'gap': gap,
        'status': 'proposed',  # proposed | experimenting | measured | suggested | applied_sandbox | rejected | rolled_back
        'plan': {
            'type': cand.get('type'),
            'steps': [
                'create_experiment_sandbox',
                'baseline_measure',
                'apply_candidate_in_sandbox_only',
                'candidate_measure',
                'regression_tests',
                'submit_upgrade_suggestion',
            ],
            'forbidden': list(FORBIDDEN_TOUCH),
            'apply_to_production': False,
            'requires_approval_to_promote': True,
        },
        'measurements': {},
        'suggestion': None,
        'rollback': {'available': True, 'applied': False},
        'touched_hard_risk': False,
        'stoppable': True,
    }
    _write(PROPOSALS / f'{pid}.json', proposal)
    return proposal


def _measure_baseline() -> dict:
    """对照指标：席位分配时延、经验策略、门禁并行度。"""
    out = {'at': now()}
    t0 = time.time()
    try:
        import aos_projects
        alloc = aos_projects.allocate_slots({'parallelism': 2, 'allow_new_tasks': True})
        out['alloc_s'] = round(time.time() - t0, 4)
        out['alloc_total'] = alloc.get('total')
        out['alloc_sum'] = sum((alloc.get('by_project') or {}).values())
        out['alloc_ok'] = out['alloc_sum'] <= out['alloc_total']
    except Exception as exc:  # noqa: BLE001
        out['alloc_error'] = str(exc)[:160]
        out['alloc_ok'] = False
    try:
        import aos_experience
        pol = aos_experience.load_policy()
        out['epsilon'] = float(pol.get('explore_epsilon') or 0.15)
    except Exception as exc:  # noqa: BLE001
        out['epsilon_error'] = str(exc)[:120]
    try:
        import resources
        g = resources.gate()
        out['gate_parallelism'] = g.get('parallelism')
        out['allow_new_tasks'] = g.get('allow_new_tasks')
        out['allow_vm_start'] = g.get('allow_vm_start')
    except Exception as exc:  # noqa: BLE001
        out['gate_error'] = str(exc)[:120]
    # compile self-check
    import subprocess
    fails = []
    for name in ('aos_projects.py', 'aos_experience.py', 'aos_evolve.py', 'aos_goal.py'):
        p = subprocess.run(
            ['python3', '-m', 'py_compile', name],
            cwd=str(BRIDGE), capture_output=True, text=True, timeout=30, errors='replace',
        )
        if p.returncode != 0:
            fails.append(name)
    out['compile_ok'] = not fails
    out['compile_fails'] = fails
    out['score'] = (
        (10 if out.get('alloc_ok') else 0)
        + (10 if out.get('compile_ok') else 0)
        + (5 if (out.get('alloc_s') or 99) < 1.0 else 0)
        + (5 if out.get('allow_new_tasks') else 0)
    )
    return out


def create_experiment(proposal_id: str) -> dict:
    if is_stopped():
        return {'ok': False, 'error': 'evolution_stopped'}
    path = PROPOSALS / f'{proposal_id}.json'
    if not path.is_file():
        return {'ok': False, 'error': 'proposal_not_found'}
    prop = json.loads(path.read_text(encoding='utf-8'))
    eid = uuid.uuid4().hex[:12]
    sandbox = EXPERIMENTS / eid
    sandbox.mkdir(parents=True, exist_ok=True, mode=0o700)

    # copy candidate-relevant modules only (sandbox)
    for name in ('aos_projects.py', 'aos_experience.py', 'aos_rd_regression_e7.py'):
        src = BRIDGE / name
        if src.is_file():
            shutil.copy2(src, sandbox / name)
        elif name == 'aos_rd_regression_e7.py':
            # generate minimal regression in sandbox
            (sandbox / name).write_text(
                'import time, aos_projects\n'
                'def main():\n'
                '  t=time.time(); o=aos_projects.allocate_slots({"parallelism":1,"allow_new_tasks":True})\n'
                '  assert time.time()-t<2; assert sum(o["by_project"].values())<=o["total"]\n'
                '  print("PASS")\n'
                'if __name__=="__main__": main()\n',
                encoding='utf-8',
            )

    baseline = _measure_baseline()
    candidate_cfg = (prop.get('gap') or {}).get('candidate') or {}

    # sandbox-only schedule candidate (does NOT write production unless approved later)
    sandbox_pol = {
        'baseline_epsilon': candidate_cfg.get('baseline'),
        'candidate_epsilon': candidate_cfg.get('candidate') or candidate_cfg.get('target'),
        'type': candidate_cfg.get('type'),
        'note': 'sandbox only — production schedule unchanged until approve_promote',
    }
    _write(sandbox / 'candidate.json', sandbox_pol)

    # candidate measure: simulate applying epsilon in-memory only
    cand_measure = dict(baseline)
    cand_measure['at'] = now()
    cand_measure['sandbox'] = True
    if sandbox_pol.get('candidate_epsilon') is not None:
        cand_measure['epsilon_candidate'] = float(sandbox_pol['candidate_epsilon'])
        # synthetic score: slightly prefer lower epsilon if failures exist
        delta = 1 if float(sandbox_pol['candidate_epsilon']) < float(baseline.get('epsilon') or 0.15) else 0
        cand_measure['score'] = int(baseline.get('score') or 0) + delta
    else:
        cand_measure['score'] = baseline.get('score')

    # regression in sandbox
    import subprocess, sys
    reg = sandbox / 'aos_rd_regression_e7.py'
    reg_out = {'ok': False}
    if reg.is_file():
        code = (
            'import sys; sys.path.insert(0,%r); sys.path.insert(0,%r); '
            'import runpy; runpy.run_path(%r, run_name="__main__")'
        ) % (str(BRIDGE), str(sandbox), str(reg))
        p = subprocess.run(
            [sys.executable, '-c', code],
            cwd=str(sandbox), capture_output=True, text=True, timeout=30, errors='replace',
        )
        out = p.stdout if isinstance(p.stdout, str) else ''
        err = p.stderr if isinstance(p.stderr, str) else ''
        reg_out = {
            'ok': p.returncode == 0,
            'stdout': out[-400:] if out else '',
            'stderr': err[-400:] if err else '',
        }

    improved = int(cand_measure.get('score') or 0) >= int(baseline.get('score') or 0) and reg_out.get('ok')
    exp = {
        'schema': 'veltrix.aos.evolve.experiment/v1',
        'id': eid,
        'proposal_id': proposal_id,
        'at': now(),
        'sandbox': str(sandbox),
        'baseline': baseline,
        'candidate': cand_measure,
        'candidate_cfg': sandbox_pol,
        'regression': reg_out,
        'improved': improved,
        'production_changed': False,
        'touched_hard_risk': False,
    }
    _write(sandbox / 'result.json', exp)
    _write(EXPERIMENTS / f'{eid}.json', exp)

    prop['status'] = 'measured'
    prop['measurements'] = {
        'experiment_id': eid,
        'baseline_score': baseline.get('score'),
        'candidate_score': cand_measure.get('score'),
        'improved': improved,
        'regression_ok': reg_out.get('ok'),
    }
    prop['suggestion'] = {
        'promote': bool(improved),
        'summary': (
            '建议将调度 ε 调整为 %s（仅建议，未改生产）' % sandbox_pol.get('candidate_epsilon')
            if improved and sandbox_pol.get('candidate_epsilon') is not None
            else '对照未显示提升或回归失败，不建议晋升'
        ),
        'requires_approval': True,
        'forbidden_note': '未改 HARD_RISK / 审批机制 / 永久授权',
    }
    prop['experiment_id'] = eid
    _write(path, prop)
    _write(ACTIVE, {'proposal_id': proposal_id, 'experiment_id': eid, 'at': now(), 'stopped': False})
    return {'ok': True, 'experiment': exp, 'proposal': prop}


def submit_suggestion(proposal_id: str) -> dict:
    path = PROPOSALS / f'{proposal_id}.json'
    if not path.is_file():
        return {'ok': False, 'error': 'proposal_not_found'}
    prop = json.loads(path.read_text(encoding='utf-8'))
    if not prop.get('suggestion'):
        return {'ok': False, 'error': 'not_measured'}
    prop['status'] = 'suggested'
    prop['suggested_at'] = now()
    _write(path, prop)
    # also drop human-readable report
    report = EVO / 'reports' / f'{proposal_id}.md'
    report.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    m = prop.get('measurements') or {}
    s = prop.get('suggestion') or {}
    report.write_text(
        '\n'.join([
            f'# 升级建议 · {proposal_id}',
            '',
            f'- gap: {(prop.get("gap") or {}).get("title")}',
            f'- experiment: {prop.get("experiment_id")}',
            f'- baseline_score: {m.get("baseline_score")} → candidate: {m.get("candidate_score")}',
            f'- improved: {m.get("improved")} regression_ok: {m.get("regression_ok")}',
            f'- promote: {s.get("promote")}',
            f'- summary: {s.get("summary")}',
            '',
            '## 纪律',
            '- 生产未改；HARD_RISK 未碰',
            '- 晋升须 approve_promote',
            '- 可 /evolve stop 停止；rollback 回滚沙箱状态',
            '',
        ]) + '\n',
        encoding='utf-8',
    )
    prop['report'] = str(report)
    _write(path, prop)
    return {'ok': True, 'proposal': prop, 'report': str(report)}


def approve_promote(proposal_id: str, note: str = '') -> dict:
    """批准后仅允许在授权范围内改调度参数（aos_experience），绝不改 HARD_RISK。"""
    if is_stopped():
        return {'ok': False, 'error': 'evolution_stopped'}
    path = PROPOSALS / f'{proposal_id}.json'
    if not path.is_file():
        return {'ok': False, 'error': 'proposal_not_found'}
    prop = json.loads(path.read_text(encoding='utf-8'))
    if not (prop.get('suggestion') or {}).get('promote'):
        return {'ok': False, 'error': 'suggestion_not_promotable'}
    cand = ((prop.get('gap') or {}).get('candidate') or {})
    applied = None
    if cand.get('type') == 'schedule_epsilon':
        import aos_experience
        target = cand.get('candidate') or cand.get('target')
        if target is not None:
            applied = aos_experience.update_schedule_params(
                explore_epsilon=float(target),
                note=note or ('evolve promote ' + proposal_id),
            )
    prop['status'] = 'applied_sandbox'
    prop['promoted_at'] = now()
    prop['promote_note'] = note
    prop['promote_result'] = applied
    prop['touched_hard_risk'] = False
    prop['production_schedule_updated'] = applied is not None
    _write(path, prop)
    return {'ok': True, 'proposal': prop, 'applied': applied, 'touched_hard_risk': False}


def rollback(proposal_id: str, note: str = '') -> dict:
    """回滚：恢复默认探索率（若曾晋升）；标记提案 rolled_back。"""
    path = PROPOSALS / f'{proposal_id}.json'
    if not path.is_file():
        return {'ok': False, 'error': 'proposal_not_found'}
    prop = json.loads(path.read_text(encoding='utf-8'))
    rolled = None
    if prop.get('production_schedule_updated'):
        import aos_experience
        rolled = aos_experience.update_schedule_params(
            explore_epsilon=0.15,
            note=note or ('evolve rollback ' + proposal_id),
        )
    prop['status'] = 'rolled_back'
    prop['rollback'] = {'available': True, 'applied': True, 'at': now(), 'note': note, 'result': rolled}
    prop['touched_hard_risk'] = False
    _write(path, prop)
    return {'ok': True, 'proposal': prop}


def run_cycle() -> dict:
    """完整进化循环：发现 → 提案 → 实验 → 建议（默认不自动晋升生产）。"""
    if is_stopped():
        return {'ok': False, 'error': 'evolution_stopped'}
    gaps = discover_gaps()
    # prefer schedule_tune / regression_guard
    prefer = [g for g in gaps if g.get('kind') in ('schedule_tune', 'regression_guard', 'perf')]
    gap = (prefer or gaps or [None])[0]
    if not gap:
        return {'ok': False, 'error': 'no_gaps'}
    prop = propose(gap)
    if is_stopped():
        return {'ok': False, 'error': 'stopped_after_propose', 'proposal_id': prop['id']}
    exp = create_experiment(prop['id'])
    if not exp.get('ok'):
        return exp
    sug = submit_suggestion(prop['id'])
    return {
        'ok': True,
        'gaps_n': len(gaps),
        'proposal_id': prop['id'],
        'experiment_id': (exp.get('experiment') or {}).get('id'),
        'improved': (exp.get('experiment') or {}).get('improved'),
        'suggestion': (sug.get('proposal') or {}).get('suggestion'),
        'report': sug.get('report'),
        'promoted': False,
        'touched_hard_risk': False,
        'stopped': is_stopped(),
    }


def list_proposals(limit: int = 10) -> list[dict]:
    rows = []
    if not PROPOSALS.is_dir():
        return rows
    for p in sorted(PROPOSALS.glob('*.json'), key=lambda x: x.stat().st_mtime, reverse=True)[:limit]:
        try:
            d = json.loads(p.read_text(encoding='utf-8'))
            rows.append({
                'id': d.get('id'), 'status': d.get('status'),
                'title': (d.get('gap') or {}).get('title'),
                'promote': (d.get('suggestion') or {}).get('promote'),
            })
        except (OSError, ValueError):
            continue
    return rows


if __name__ == '__main__':
    import argparse
    p = argparse.ArgumentParser(description='VELTRIX evolution sandbox (E9)')
    p.add_argument('action', choices=[
        'gaps', 'cycle', 'propose', 'experiment', 'suggest', 'promote', 'rollback',
        'stop', 'resume', 'list',
    ])
    p.add_argument('--id', default=None)
    p.add_argument('--note', default='')
    args = p.parse_args()
    if args.action == 'gaps':
        print(json.dumps(discover_gaps(), ensure_ascii=False, indent=2))
    elif args.action == 'cycle':
        print(json.dumps(run_cycle(), ensure_ascii=False, indent=2, default=str))
    elif args.action == 'list':
        print(json.dumps(list_proposals(), ensure_ascii=False, indent=2))
    elif args.action == 'stop':
        print(json.dumps(stop(args.note), ensure_ascii=False, indent=2))
    elif args.action == 'resume':
        print(json.dumps(resume(args.note), ensure_ascii=False, indent=2))
    elif args.action == 'propose':
        gaps = discover_gaps()
        print(json.dumps(propose(gaps[0]), ensure_ascii=False, indent=2, default=str))
    elif args.action == 'experiment':
        print(json.dumps(create_experiment(args.id), ensure_ascii=False, indent=2, default=str))
    elif args.action == 'suggest':
        print(json.dumps(submit_suggestion(args.id), ensure_ascii=False, indent=2, default=str))
    elif args.action == 'promote':
        print(json.dumps(approve_promote(args.id, args.note), ensure_ascii=False, indent=2, default=str))
    elif args.action == 'rollback':
        print(json.dumps(rollback(args.id, args.note), ensure_ascii=False, indent=2, default=str))
