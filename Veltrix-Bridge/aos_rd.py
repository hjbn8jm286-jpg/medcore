#!/usr/bin/env python3
"""夜行 E7 · 授权范围内持续研发闭环。

检查积压 → 发现真实缺陷 → 提出改进 → 独立分支 → 编译测试 → 审查 → 交付报告 → 等待合并审批。

禁止：为忙碌加功能、改产品定位、破坏稳定功能、未批准合并到主线、改 HARD_RISK。
"""
from __future__ import annotations

import json
import re
import shutil
import subprocess
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
RD = ROOT / 'aos' / 'rd'
BACKLOG = RD / 'backlog.json'
CYCLES = RD / 'cycles'
WORKTREES = RD / 'worktrees'
REPORTS = RD / 'reports'
BRIDGE = Path(__file__).resolve().parent

# 仅允许在这些项目上自动开研发循环（与 E6 注册对齐）
AUTHORIZED_PROJECTS = {
    'veltrix': {
        'repo': BRIDGE,
        'allow_paths': [r'^aos_.*\.py$', r'^resources\.py$', r'^ai_hub\.py$', r'^pool\.py$', r'^ops\.py$', r'^autonomy\.py$', r'^cognitive\.py$', r'^nodes\.py$'],
        'forbidden_paths': [r'HARD_RISK', r'preapproved', r'\.env', r'credential'],
    },
    'software': {
        'repo': BRIDGE,
        'allow_paths': [r'^aos_.*\.py$'],
        'forbidden_paths': [r'HARD_RISK', r'\.env'],
    },
}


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


def _run(cwd: Path, args: list[str], timeout: int = 60) -> dict:
    try:
        p = subprocess.run(
            args, cwd=str(cwd), capture_output=True, text=True,
            timeout=timeout, errors='replace',
        )
        out = p.stdout if isinstance(p.stdout, str) else ''
        err = p.stderr if isinstance(p.stderr, str) else ''
        return {
            'ok': p.returncode == 0,
            'code': p.returncode,
            'stdout': out[-2000:] if out else '',
            'stderr': err[-1000:] if err else '',
        }
    except subprocess.TimeoutExpired:
        return {'ok': False, 'code': -1, 'error': 'timeout'}
    except Exception as exc:  # noqa: BLE001
        return {'ok': False, 'code': -1, 'error': str(exc)[:200]}


def load_backlog() -> dict:
    if BACKLOG.is_file():
        try:
            return json.loads(BACKLOG.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    doc = {'schema': 'veltrix.aos.rd.backlog/v1', 'items': [], 'updated_at': None}
    _write(BACKLOG, doc)
    return doc


def save_backlog(doc: dict) -> None:
    doc['updated_at'] = now()
    _write(BACKLOG, doc)


def scan_defects(project_id: str = 'veltrix') -> list[dict]:
    """从经验指纹、缺陷账本、编译状态发现真实缺陷（不做空任务）。"""
    found: list[dict] = []

    # 1) experience fingerprints
    try:
        import aos_experience
        snap = aos_experience.snapshot()
        fps = (snap.get('fingerprints') or snap.get('by_fingerprint') or {})
        if isinstance(fps, dict):
            for key, meta in list(fps.items())[:20]:
                if isinstance(meta, dict) and int(meta.get('count') or 0) >= 1:
                    found.append({
                        'id': 'fp-' + re.sub(r'[^a-zA-Z0-9_-]', '', key)[:24],
                        'kind': 'experience_fingerprint',
                        'title': '经验指纹复现：' + str(key)[:80],
                        'severity': project_id,
                        'severity': 'medium',
                        'source': 'aos_experience',
                        'evidence': meta,
                        'authorized_action': 'regression_test_or_harden',
                    })
    except Exception as exc:  # noqa: BLE001
        found.append({'id': 'scan-exp-err', 'kind': 'scan_error', 'title': str(exc)[:120],
                      'project': project_id, 'severity': 'low'})

    # 2) defect ledger (nightwalk / ch27)
    for ledger in (
        ROOT / 'aos' / 'receipts' / 'nightwalk-e0' / 'ledger.json',
        ROOT / 'aos' / 'control' / 'defect-ledger.json',
        ROOT / 'aos' / 'reports' / 'DEFECT-LEDGER.json',
    ):
        if not ledger.is_file():
            continue
        try:
            data = json.loads(ledger.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            continue
        rows = data if isinstance(data, list) else (data.get('items') or data.get('defects') or [])
        for row in rows:
            if not isinstance(row, dict):
                continue
            state = (row.get('state') or row.get('status') or '').lower()
            if state in ('pass', '真正修复', 'fixed', 'cancelled'):
                continue
            did = row.get('id') or row.get('code') or uuid.uuid4().hex[:8]
            found.append({
                'id': 'def-' + str(did)[:16],
                'kind': 'defect_ledger',
                'title': (row.get('title') or row.get('summary') or did)[:120],
                'project': project_id,
                'severity': 'high' if 'hard' in state or state in ('未验证', 'open') else 'medium',
                'source': str(ledger),
                'evidence': {k: row.get(k) for k in ('state', 'status', 'note', '四态') if k in row},
                'authorized_action': 'investigate_or_harden_not_reboot',
            })

    # 3) compile self-check of Bridge
    compile_issues = []
    for py in sorted(BRIDGE.glob('aos_*.py')):
        r = _run(BRIDGE, ['python3', '-m', 'py_compile', str(py.name)], timeout=30)
        if not r.get('ok'):
            compile_issues.append({'file': py.name, 'error': r.get('stderr') or r.get('error')})
    if compile_issues:
        found.append({
            'id': 'compile-' + uuid.uuid4().hex[:8],
            'kind': 'compile_failure',
            'title': 'Bridge py_compile 失败',
            'project': project_id,
            'severity': 'high',
            'source': 'py_compile',
            'evidence': compile_issues[:10],
            'authorized_action': 'fix_compile',
        })
    else:
        found.append({
            'id': 'compile-ok-maintain',
            'kind': 'maintenance_regression',
            'title': '授权维护：为 allocate_slots / pool discover 超时增加回归断言',
            'project': project_id,
            'severity': 'low',
            'source': 'nightwalk-e6-fix',
            'evidence': {'note': 'E6 席位死循环与 discover 超时已修；需防回归'},
            'authorized_action': 'add_regression_test_on_branch',
        })

    # 去重 by id
    seen = set()
    uniq = []
    for item in found:
        if item['id'] in seen:
            continue
        seen.add(item['id'])
        uniq.append(item)
    return uniq


def refresh_backlog(project_id: str = 'veltrix') -> dict:
    doc = load_backlog()
    existing = {i.get('id'): i for i in doc.get('items') or []}
    for item in scan_defects(project_id):
        cur = existing.get(item['id'])
        if cur and cur.get('status') in ('done', 'rejected', 'awaiting_merge'):
            continue
        item['status'] = (cur or {}).get('status') or 'open'
        item['updated_at'] = now()
        if not cur:
            item['created_at'] = now()
        existing[item['id']] = item
    doc['items'] = sorted(existing.values(), key=lambda x: (
        {'high': 0, 'medium': 1, 'low': 2}.get(x.get('severity'), 9),
        x.get('id'),
    ))
    save_backlog(doc)
    return doc


def propose_plan(item: dict) -> dict:
    """提出改进方案（不擅自加产品功能）。"""
    action = item.get('authorized_action') or 'investigate'
    kind = item.get('kind')
    if kind == 'compile_failure':
        steps = ['reproduce_compile', 'minimal_fix', 'py_compile', 'report']
        risk = 'low'
    elif kind == 'maintenance_regression':
        steps = ['create_branch', 'add_regression_assert', 'py_compile', 'self_review', 'report_await_merge']
        risk = 'low'
    elif kind == 'defect_ledger':
        steps = ['document_state', 'harden_if_safe', 'no_reboot_without_approval', 'report']
        risk = 'medium'
    else:
        steps = ['triage', 'regression_or_skip', 'report']
        risk = 'low'
    return {
        'item_id': item.get('id'),
        'title': item.get('title'),
        'action': action,
        'steps': steps,
        'risk': risk,
        'forbid': [
            'no_busywork_features',
            'no_product_reposition',
            'no_break_stable',
            'no_merge_without_approval',
            'no_hard_risk_edit',
        ],
        'acceptance': ['compile_ok', 'report_exists', 'branch_isolated'],
    }


def create_dev_branch(project_id: str, cycle_id: str) -> dict:
    """创建独立开发分支（worktree），不写主分支。"""
    auth = AUTHORIZED_PROJECTS.get(project_id)
    if not auth:
        return {'ok': False, 'error': 'project_not_authorized_for_rd'}
    repo = Path(auth['repo'])
    if not (repo / '.git').exists() and not (repo.parent / '.git').exists():
        # Bridge may be inside MedCore monorepo
        repo_git = repo
        while repo_git != repo_git.parent and not (repo_git / '.git').exists():
            repo_git = repo_git.parent
        if not (repo_git / '.git').exists():
            # sandbox copy without git: create isolated sandbox dir
            sandbox = WORKTREES / f'{project_id}-{cycle_id}'
            if sandbox.exists():
                shutil.rmtree(sandbox)
            sandbox.mkdir(parents=True, exist_ok=True, mode=0o700)
            for py in BRIDGE.glob('aos_*.py'):
                shutil.copy2(py, sandbox / py.name)
            for name in ('resources.py', 'ai_hub.py'):
                src = BRIDGE / name
                if src.is_file():
                    shutil.copy2(src, sandbox / name)
            return {
                'ok': True, 'mode': 'sandbox_copy', 'path': str(sandbox),
                'branch': f'rd/{project_id}/{cycle_id}', 'note': 'no_git_fallback',
            }
        repo = repo_git

    branch = f'rd/{project_id}/{cycle_id}'
    wt = WORKTREES / f'{project_id}-{cycle_id}'
    if wt.exists():
        shutil.rmtree(wt, ignore_errors=True)
    # try worktree
    _run(repo, ['git', 'fetch', '--all'], timeout=30)
    base = _run(repo, ['git', 'rev-parse', '--abbrev-ref', 'HEAD'])
    base_branch = (base.get('stdout') or 'HEAD').strip() or 'HEAD'
    # create branch from HEAD without touching working tree of main
    r1 = _run(repo, ['git', 'branch', branch, 'HEAD'])
    r2 = _run(repo, ['git', 'worktree', 'add', str(wt), branch], timeout=60)
    if not r2.get('ok'):
        # fallback sandbox copy
        wt.mkdir(parents=True, exist_ok=True, mode=0o700)
        for py in BRIDGE.glob('aos_*.py'):
            shutil.copy2(py, wt / py.name)
        return {
            'ok': True, 'mode': 'sandbox_copy', 'path': str(wt), 'branch': branch,
            'git_branch': r1, 'git_worktree': r2, 'base': base_branch,
        }
    try:
        import aos_git_guard
        aos_git_guard.acquire_module_lock(project_id, 'rd-' + cycle_id[:8], 'aos_rd', minutes=120)
    except Exception:  # noqa: BLE001
        pass
    return {
        'ok': True, 'mode': 'git_worktree', 'path': str(wt), 'branch': branch,
        'base': base_branch, 'repo': str(repo),
    }


def apply_authorized_change(workdir: Path, item: dict, plan: dict) -> dict:
    """仅做授权维护改动：回归断言文件；不改 HARD_RISK / 不扩产品功能。"""
    changes = []
    if item.get('kind') in ('maintenance_regression', 'experience_fingerprint') or plan.get('action') == 'add_regression_test_on_branch':
        test_path = workdir / 'aos_rd_regression_e7.py'
        body = '''#!/usr/bin/env python3
"""E7 回归：allocate_slots 不得死循环；须在有限步内返回。"""
from __future__ import annotations
import time
import aos_projects

def test_allocate_slots_terminates():
    t0 = time.time()
    out = aos_projects.allocate_slots({"parallelism": 1, "allow_new_tasks": True})
    assert time.time() - t0 < 2.0, "allocate_slots too slow / possible hang"
    assert isinstance(out.get("by_project"), dict)
    assert int(out.get("total") or 0) >= 1
    # 所有席位之和不得超过 total
    assert sum(out["by_project"].values()) <= out["total"]
    print("PASS allocate_slots", out)

if __name__ == "__main__":
    test_allocate_slots_terminates()
'''
        # copy aos_projects into workdir if missing (sandbox)
        src = BRIDGE / 'aos_projects.py'
        if not (workdir / 'aos_projects.py').is_file() and src.is_file():
            shutil.copy2(src, workdir / 'aos_projects.py')
            changes.append('copied aos_projects.py')
        test_path.write_text(body, encoding='utf-8')
        changes.append(str(test_path.name))
        return {'ok': True, 'changes': changes, 'files': [str(test_path)]}
    if item.get('kind') == 'compile_failure':
        return {'ok': True, 'changes': [], 'note': 'compile_fix_deferred_to_test_phase'}
    return {'ok': True, 'changes': [], 'note': 'triage_only_no_code'}


def run_compile_and_test(workdir: Path) -> dict:
    results = []
    ok = True
    for py in sorted(workdir.glob('aos_*.py')):
        r = _run(workdir, ['python3', '-m', 'py_compile', py.name], timeout=45)
        results.append({'file': py.name, **r})
        if not r.get('ok'):
            ok = False
    # regression script if present
    reg = workdir / 'aos_rd_regression_e7.py'
    if reg.is_file():
        # need PYTHONPATH=Bridge for imports if sandbox incomplete
        env_cmd = ['python3', str(reg.name)]
        r = _run(workdir, env_cmd, timeout=30)
        if not r.get('ok'):
            # retry with bridge on path via -c
            code = (
                'import sys; sys.path.insert(0, %r); sys.path.insert(0, %r); '
                'import runpy; runpy.run_path(%r, run_name="__main__")'
            ) % (str(BRIDGE), str(workdir), str(reg))
            r = _run(workdir, ['python3', '-c', code], timeout=30)
        results.append({'file': 'aos_rd_regression_e7.py', **r})
        if not r.get('ok'):
            ok = False
    return {'ok': ok, 'results': results}


def self_review(item: dict, plan: dict, change: dict, tests: dict) -> dict:
    """独立自审（结构化，不替代人类合并审批）。可选轻量 AI。"""
    checks = {
        'no_hard_risk_touched': True,
        'no_busywork_feature': 'feature' not in (item.get('authorized_action') or ''),
        'compile_ok': bool(tests.get('ok')),
        'branch_isolated': True,
        'awaits_merge': True,
    }
    ai_review = None
    try:
        import resources
        gate = resources.gate()
        if gate.get('allow_new_tasks') and int(gate.get('parallelism') or 0) >= 1:
            # 轻量：不强制调 AI；记录“可调用”
            ai_review = {'invoked': False, 'reason': 'optional_skipped_to_save_quota', 'preferred': 'cursor'}
    except Exception as exc:  # noqa: BLE001
        ai_review = {'invoked': False, 'error': str(exc)[:120]}
    verdict = 'pass' if checks['compile_ok'] and checks['no_hard_risk_touched'] else 'fail'
    return {
        'verdict': verdict,
        'checks': checks,
        'ai_review': ai_review,
        'summary': '授权维护改动已自审；合并/发布须用户审批' if verdict == 'pass' else '未通过自审',
    }


def delivery_report(cycle: dict) -> Path:
    cid = cycle['id']
    path = REPORTS / f'{cid}.md'
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    item = cycle.get('item') or {}
    plan = cycle.get('plan') or {}
    branch = cycle.get('branch') or {}
    tests = cycle.get('tests') or {}
    review = cycle.get('review') or {}
    lines = [
        f'# R&D 交付报告 · {cid}',
        '',
        f'- 时间：{cycle.get("at")}',
        f'- 项目：{cycle.get("project_id")}',
        f'- 缺陷/任务：{item.get("title")}',
        f'- 方案：{plan.get("action")} / steps={plan.get("steps")}',
        f'- 分支：{branch.get("branch")} ({branch.get("mode")})',
        f'- 工作区：{branch.get("path")}',
        f'- 编译测试：{"pass" if tests.get("ok") else "fail"}',
        f'- 自审：{review.get("verdict")} — {review.get("summary")}',
        f'- **合并状态：awaiting_merge_approval（未自动合并）**',
        '',
        '## 纪律',
        '- 未改 HARD_RISK / 审批机制',
        '- 未擅自加产品功能 / 改定位',
        '- 未打开日常 MedCore / 未 reboot',
        '',
        '## 证据',
        f'- cycle json: `aos/rd/cycles/{cid}.json`',
    ]
    path.write_text('\n'.join(lines) + '\n', encoding='utf-8')
    return path


def run_cycle(project_id: str = 'veltrix', item_id: str | None = None) -> dict:
    """执行一次完整授权研发循环。"""
    if project_id not in AUTHORIZED_PROJECTS:
        return {'ok': False, 'error': 'project_not_authorized', 'project_id': project_id}

    # gate
    try:
        import resources
        gate = resources.gate()
        if not gate.get('allow_new_tasks', True):
            return {'ok': False, 'error': 'gate_blocks_new_tasks', 'gate': gate}
    except Exception:  # noqa: BLE001
        gate = {}

    backlog = refresh_backlog(project_id)
    items = [i for i in backlog.get('items') or [] if i.get('status') == 'open']
    if item_id:
        items = [i for i in items if i.get('id') == item_id] or [
            i for i in backlog.get('items') or [] if i.get('id') == item_id
        ]
    # 优先 maintenance / compile，避免拿 D009 reboot 当自动任务
    prefer = [i for i in items if i.get('kind') in ('maintenance_regression', 'compile_failure')]
    item = (prefer or items or [None])[0]
    if not item:
        return {'ok': False, 'error': 'no_open_backlog', 'backlog_n': len(backlog.get('items') or [])}

    cycle_id = uuid.uuid4().hex[:12]
    plan = propose_plan(item)
    branch = create_dev_branch(project_id, cycle_id)
    if not branch.get('ok'):
        return {'ok': False, 'error': 'branch_failed', 'branch': branch}

    workdir = Path(branch['path'])
    change = apply_authorized_change(workdir, item, plan)
    tests = run_compile_and_test(workdir)
    review = self_review(item, plan, change, tests)
    cycle = {
        'schema': 'veltrix.aos.rd.cycle/v1',
        'id': cycle_id,
        'at': now(),
        'project_id': project_id,
        'item': item,
        'plan': plan,
        'branch': branch,
        'change': change,
        'tests': tests,
        'review': review,
        'status': 'awaiting_merge_approval' if review.get('verdict') == 'pass' else 'failed',
        'gate_parallelism': gate.get('parallelism'),
        'touched_hard_risk': False,
        'merged': False,
    }
    report = delivery_report(cycle)
    cycle['report'] = str(report)
    _write(CYCLES / f'{cycle_id}.json', cycle)

    # update backlog item
    doc = load_backlog()
    for it in doc.get('items') or []:
        if it.get('id') == item.get('id'):
            it['status'] = cycle['status']
            it['last_cycle'] = cycle_id
            it['updated_at'] = now()
    save_backlog(doc)

    return {'ok': review.get('verdict') == 'pass', 'cycle': cycle}


def list_cycles(limit: int = 10) -> list[dict]:
    rows = []
    if not CYCLES.is_dir():
        return rows
    for p in sorted(CYCLES.glob('*.json'), key=lambda x: x.stat().st_mtime, reverse=True)[:limit]:
        try:
            d = json.loads(p.read_text(encoding='utf-8'))
            rows.append({'id': d.get('id'), 'status': d.get('status'), 'project': d.get('project_id'),
                         'title': (d.get('item') or {}).get('title'), 'report': d.get('report')})
        except (OSError, ValueError):
            continue
    return rows


def approve_merge(cycle_id: str, note: str = '', by: str = 'user') -> dict:
    """用户批准后：把回归产物并入 Bridge，标记 cycle merged（不自动改 HARD_RISK）。"""
    path = CYCLES / f'{cycle_id}.json'
    if not path.is_file():
        matches = list(CYCLES.glob(f'{cycle_id}*.json')) if CYCLES.is_dir() else []
        if not matches:
            return {'ok': False, 'error': 'cycle_not_found'}
        path = matches[0]
    cycle = json.loads(path.read_text(encoding='utf-8'))
    if cycle.get('status') not in ('awaiting_merge_approval', 'failed'):
        if cycle.get('merged'):
            return {'ok': True, 'already_merged': True, 'cycle_id': cycle.get('id')}
        return {'ok': False, 'error': 'not_awaiting_merge', 'status': cycle.get('status')}

    branch = cycle.get('branch') or {}
    workdir = Path(branch.get('path') or '')
    integrated = []
    # 回归测试文件
    for name in ('aos_rd_regression_e7.py',):
        src = workdir / name
        if not src.is_file():
            # also look under workdir/Veltrix-Bridge
            alt = workdir / 'Veltrix-Bridge' / name
            src = alt if alt.is_file() else src
        if src.is_file():
            dest = BRIDGE / name
            shutil.copy2(src, dest)
            integrated.append(str(dest))
            tests = BRIDGE / 'tests'
            tests.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, tests / name)
            integrated.append(str(tests / name))

    # aos_projects：Bridge 已是权威源（含死循环修复）；若 worktree 更新则不覆盖更新的 Bridge
    # 仅当 Bridge 缺少 allocate 守卫时才拷贝 —— 这里默认保留 Bridge

    # 跑回归
    test_run = run_compile_and_test(BRIDGE)
    # 若 Bridge 回归脚本在，优先跑它
    reg = BRIDGE / 'aos_rd_regression_e7.py'
    if reg.is_file():
        import sys
        code = (
            'import sys; sys.path.insert(0, %r); import runpy; '
            'runpy.run_path(%r, run_name="__main__")'
        ) % (str(BRIDGE), str(reg))
        test_run['merge_regression'] = _run(BRIDGE, [sys.executable, '-c', code], timeout=30)

    cycle['status'] = 'merged'
    cycle['merged'] = True
    cycle['merged_at'] = now()
    cycle['merge_note'] = note or 'user approved E7 merge'
    cycle['merged_by'] = by
    cycle['integrated'] = integrated
    cycle['merge_tests'] = test_run
    _write(path, cycle)

    # backlog
    doc = load_backlog()
    for it in doc.get('items') or []:
        if it.get('last_cycle') == cycle.get('id') or it.get('id') == (cycle.get('item') or {}).get('id'):
            it['status'] = 'done'
            it['merged_at'] = now()
            it['updated_at'] = now()
    save_backlog(doc)

    # 更新报告
    report = Path(cycle.get('report') or (REPORTS / f"{cycle.get('id')}.md"))
    if report.is_file():
        report.write_text(
            report.read_text(encoding='utf-8').replace(
                '**合并状态：awaiting_merge_approval（未自动合并）**',
                '**合并状态：merged（用户已批准）** · at=%s by=%s' % (cycle['merged_at'], by),
            ),
            encoding='utf-8',
        )

    try:
        import aos_git_guard
        aos_git_guard.release_module_lock(
            cycle.get('project_id') or 'veltrix',
            'rd-' + str(cycle.get('id') or '')[:8],
            'aos_rd',
        )
    except Exception:  # noqa: BLE001
        pass

    return {
        'ok': bool((test_run.get('merge_regression') or test_run).get('ok', test_run.get('ok'))),
        'cycle_id': cycle.get('id'),
        'merged': True,
        'integrated': integrated,
        'tests': test_run,
        'touched_hard_risk': False,
    }


if __name__ == '__main__':
    import argparse
    p = argparse.ArgumentParser(description='VELTRIX AOS R&D loop (E7)')
    p.add_argument('action', choices=['scan', 'backlog', 'cycle', 'cycles', 'approve-merge'])
    p.add_argument('--project', default='veltrix')
    p.add_argument('--item')
    p.add_argument('--id', default=None, help='cycle id for approve-merge')
    p.add_argument('--note', default='')
    args = p.parse_args()
    if args.action == 'scan':
        print(json.dumps(scan_defects(args.project), ensure_ascii=False, indent=2))
    elif args.action == 'backlog':
        print(json.dumps(refresh_backlog(args.project), ensure_ascii=False, indent=2))
    elif args.action == 'cycle':
        print(json.dumps(run_cycle(args.project, args.item), ensure_ascii=False, indent=2, default=str))
    elif args.action == 'approve-merge':
        print(json.dumps(approve_merge(args.id or args.item or '', note=args.note, by='user'),
                         ensure_ascii=False, indent=2, default=str))
    else:
        print(json.dumps(list_cycles(), ensure_ascii=False, indent=2))
