#!/usr/bin/env python3
"""VELTRIX Git Guardian（最小实现）——多智能体工作区隔离约定 + 安全检查。

复用 ai_hub worktree；禁止 force-push / 覆盖主分支 / 删除未提交用户改动。
"""
from __future__ import annotations

import argparse
import json
import subprocess
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
LOCKS = ROOT / 'aos' / 'git' / 'locks.json'


def now():
    return datetime.now(timezone.utc).isoformat()


def _run(cwd, args):
    return subprocess.run(args, cwd=str(cwd), capture_output=True, text=True)


def inspect(repo: Path) -> dict:
    repo = Path(repo)
    if not (repo / '.git').exists():
        return {'ok': False, 'error': '不是 git 仓库', 'repo': str(repo)}
    branch = _run(repo, ['git', 'rev-parse', '--abbrev-ref', 'HEAD']).stdout.strip()
    dirty = _run(repo, ['git', 'status', '--porcelain']).stdout
    upstream = _run(repo, ['git', 'rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}'])
    return {
        'ok': True,
        'repo': str(repo),
        'branch': branch,
        'dirty_lines': len([l for l in dirty.splitlines() if l.strip()]),
        'has_upstream': upstream.returncode == 0,
        'at': now(),
        'policy': {
            'force_push': 'forbidden',
            'direct_main_write_by_ai': 'forbidden',
            'require_worktree': True,
            'require_review_before_merge': True,
        },
    }


def acquire_module_lock(project: str, module: str, owner: str, minutes: int = 60) -> dict:
    locks = {}
    if LOCKS.is_file():
        try:
            locks = json.loads(LOCKS.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            locks = {}
    key = project + '::' + module
    existing = locks.get(key)
    ts = datetime.now(timezone.utc).timestamp()
    if existing and existing.get('expires_ts', 0) > ts and existing.get('owner') != owner:
        return {'acquired': False, 'reason': '模块锁被占用', 'lock': existing}
    locks[key] = {
        'project': project, 'module': module, 'owner': owner,
        'acquired_at': now(), 'expires_ts': ts + max(1, minutes) * 60,
    }
    LOCKS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    LOCKS.write_text(json.dumps(locks, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'acquired': True, 'lock': locks[key]}


def release_module_lock(project: str, module: str, owner: str) -> dict:
    if not LOCKS.is_file():
        return {'released': False, 'reason': '无锁文件'}
    locks = json.loads(LOCKS.read_text(encoding='utf-8'))
    key = project + '::' + module
    existing = locks.get(key)
    if not existing:
        return {'released': False, 'reason': '无此锁'}
    if existing.get('owner') != owner:
        return {'released': False, 'reason': '非锁持有者', 'lock': existing}
    del locks[key]
    LOCKS.write_text(json.dumps(locks, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'released': True}


def assert_safe_push(repo: Path, remote_branch: str = '') -> dict:
    """拒绝 force 语义；主分支直接推送标记为需审批。"""
    info = inspect(repo)
    if not info.get('ok'):
        return info
    branch = info['branch']
    protected = branch in ('main', 'master', 'release', 'production')
    return {
        'ok': True,
        'allow_push': not protected,
        'needs_approval': protected,
        'force_push_allowed': False,
        'branch': branch,
        'reason': ('受保护分支，禁止 AI 直接推送' if protected else '功能分支可推送'),
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description='AOS Git Guardian')
    sub = parser.add_subparsers(dest='action', required=True)
    i = sub.add_parser('inspect')
    i.add_argument('--repo', type=Path, required=True)
    a = sub.add_parser('lock')
    a.add_argument('--project', required=True)
    a.add_argument('--module', required=True)
    a.add_argument('--owner', required=True)
    a.add_argument('--minutes', type=int, default=60)
    r = sub.add_parser('unlock')
    r.add_argument('--project', required=True)
    r.add_argument('--module', required=True)
    r.add_argument('--owner', required=True)
    p = sub.add_parser('assert-push')
    p.add_argument('--repo', type=Path, required=True)
    args = parser.parse_args(argv)
    if args.action == 'inspect':
        print(json.dumps(inspect(args.repo), ensure_ascii=False, indent=2))
    elif args.action == 'lock':
        print(json.dumps(acquire_module_lock(args.project, args.module, args.owner, args.minutes),
                         ensure_ascii=False, indent=2))
    elif args.action == 'unlock':
        print(json.dumps(release_module_lock(args.project, args.module, args.owner),
                         ensure_ascii=False, indent=2))
    elif args.action == 'assert-push':
        print(json.dumps(assert_safe_push(args.repo), ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
