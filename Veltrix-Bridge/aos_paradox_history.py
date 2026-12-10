#!/usr/bin/env python3
"""PARADOX P5 · 时间回溯：从 Git 历史点开隔离实验（不覆盖生产）。"""
from __future__ import annotations

import subprocess
from datetime import datetime, timezone
from pathlib import Path

BRIDGE = Path(__file__).resolve().parent


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _git(*args, cwd: Path | None = None) -> dict:
    try:
        p = subprocess.run(['git', *args], cwd=str(cwd or BRIDGE),
                           capture_output=True, text=True, timeout=60)
        return {'ok': p.returncode == 0, 'stdout': (p.stdout or '').strip(),
                'stderr': (p.stderr or '')[:300]}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:160]}


def list_decision_points(limit: int = 12) -> dict:
    # 不限定路径，避免 monorepo 稀疏历史导致空结果
    log = _git('log', f'-{limit}', '--oneline')
    commits = []
    if log.get('ok'):
        for line in (log.get('stdout') or '').splitlines():
            parts = line.split(' ', 1)
            if parts and parts[0]:
                commits.append({'sha': parts[0], 'subject': parts[1] if len(parts) > 1 else ''})
    if not commits:
        # 回退：当前 HEAD 作为唯一点（仍可开隔离回溯世界）
        head = _git('rev-parse', 'HEAD')
        if head.get('ok') and head.get('stdout'):
            commits = [{'sha': head['stdout'][:40], 'subject': 'HEAD'}]
    return {'ok': True, 'commits': commits, 'n': len(commits), 'repo': str(BRIDGE)}


def replay_from(*, sha: str, hypothesis: str) -> dict:
    """检出历史 SHA 到新 worktree/sandbox，禁止改当前工作树生产状态。"""
    sha = (sha or '').strip()
    if not sha:
        return {'ok': False, 'error': 'sha_required'}
    # 验证 sha 存在
    v = _git('rev-parse', '--verify', sha)
    if not v.get('ok'):
        return {'ok': False, 'error': 'bad_sha', 'detail': v}
    from aos_paradox_worlds import create_world, record_result
    w = create_world(
        title=f'回溯·{sha[:8]}',
        hypothesis=hypothesis or f'从 {sha[:8]} 重验曾放弃路线',
        route=f'history_replay:{sha[:12]}',
        budget_units=2,
        acceptance=['isolated_from_prod', 'compare_metrics_recorded'],
    )
    if not w.get('ok'):
        return w
    world = w['world']
    path = Path((world.get('isolation') or {}).get('path') or '')
    # 若是 git worktree，尝试 reset 到历史点（仅该 worktree）
    note = 'sandbox_only'
    if (world.get('isolation') or {}).get('mode') == 'git_worktree' and path.is_dir():
        r = _git('reset', '--hard', sha, cwd=path)
        note = 'worktree_reset' if r.get('ok') else f"reset_failed:{r.get('stderr')}"
        if not r.get('ok'):
            # 不破坏：保留世界，标记
            record_result(world['id'], kind='history', summary=note, success=False, evidence=r)
    else:
        # sandbox：记录目标 sha，复制该 commit 下单文件样本作证据
        show = _git('show', f'{sha}:aos_circuit.py')
        if path.is_dir() and show.get('ok') and show.get('stdout'):
            (path / f'HIST_{sha[:8]}_aos_circuit.py.snippet').write_text(
                (show['stdout'] or '')[:2000], encoding='utf-8')
            note = 'snippet_extracted'
    record_result(world['id'], kind='history', summary=f'replay {sha[:8]} ({note})',
                  evidence={'sha': sha, 'note': note}, success=True)
    return {
        'ok': True, 'world_id': world['id'], 'sha': sha, 'note': note,
        'warning': '禁止直接覆盖当前生产版本', 'at': now(),
    }
