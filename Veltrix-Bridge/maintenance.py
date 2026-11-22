#!/usr/bin/env python3
"""VELTRIX 维护 —— 扫描、预览、安全清理。

安全规则：
  - dry-run 只统计，不删除
  - --apply 必须同时带 --approved（删除类操作 = Shield 高风险）
  - 每次 apply 写审计；默认只清理「超过 N 天」的项

CLI：
  maintenance.py scan
  maintenance.py clean --target worktrees [--older-than 7] [--apply --approved]
  maintenance.py archive --older-than 30
"""
import argparse
import json
import shutil
import subprocess
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

HOME = Path.home() / 'Veltrix-Workspace'
TARGETS = {
    'worktrees': HOME / 'tri-ai-work',
    'tasks': HOME / 'reports' / 'tri-ai',
    'plans': HOME / 'reports' / 'cognitive',
    'archive': HOME / 'archive',
}


def _dir_size(path):
    total = 0
    for item in path.rglob('*'):
        try:
            if item.is_file():
                total += item.stat().st_size
        except OSError:
            continue
    return total


def scan():
    rows = []
    worktrees = [d for d in TARGETS['worktrees'].glob('*/*') if d.is_dir()] if TARGETS['worktrees'].is_dir() else []
    rows.append({'target': 'worktrees', 'count': len(worktrees),
                 'size_kb': round(_dir_size(TARGETS['worktrees']) / 1024) if TARGETS['worktrees'].is_dir() else 0})
    for name in ('tasks', 'plans'):
        path = TARGETS[name]
        files = list(path.glob('*.json')) if path.is_dir() else []
        rows.append({'target': name, 'count': len(files),
                     'size_kb': round(sum(f.stat().st_size for f in files) / 1024) if files else 0})
    return {'rows': rows, 'note': '删除需 clean --apply --approved'}


def _cutoff(days):
    return (datetime.now(timezone.utc) - timedelta(days=days)).timestamp()


def clean(target, older_than_days=0, apply=False, approved=False):
    import policy
    if target not in ('worktrees', 'tasks', 'plans'):
        raise ValueError('未知清理目标：' + target)
    verdict = policy.check('删除 ' + target + ' 旧数据')
    if apply and not approved:
        return {'ok': False, 'applied': False, 'tier': verdict['tier'],
                'reason': '删除属高风险，需 --approved 明确确认'}
    cutoff = _cutoff(older_than_days)
    selected = []
    root = TARGETS[target]
    if target == 'worktrees':
        candidates = [d for d in root.glob('*/*') if d.is_dir()] if root.is_dir() else []
    else:
        candidates = list(root.glob('*.json')) if root.is_dir() else []
    for item in candidates:
        try:
            if older_than_days <= 0 or item.stat().st_mtime < cutoff:
                selected.append(item)
        except OSError:
            continue
    if not apply:
        return {'ok': True, 'applied': False, 'tier': verdict['tier'],
                'dry_run': True, 'would_delete': len(selected),
                'sample': [str(p) for p in selected[:5]]}
    removed = 0
    for item in selected:
        try:
            if item.is_dir():
                shutil.rmtree(item)
            else:
                item.unlink()
            removed += 1
        except OSError:
            continue
    policy.audit({'kind': 'maintenance_clean', 'target': target,
                  'removed': removed, 'older_than_days': older_than_days})
    return {'ok': True, 'applied': True, 'removed': removed, 'tier': verdict['tier']}


def archive(older_than_days=30):
    """把旧任务记录移动到 archive 目录（不删除）。"""
    destination = TARGETS['archive']
    destination.mkdir(parents=True, exist_ok=True, mode=0o700)
    cutoff = _cutoff(older_than_days)
    moved = 0
    for item in TARGETS['tasks'].glob('*.json'):
        try:
            if item.stat().st_mtime < cutoff:
                shutil.move(str(item), str(destination / item.name))
                moved += 1
        except OSError:
            continue
    return {'archived': moved, 'destination': str(destination), 'older_than_days': older_than_days}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('scan')
    clean_p = sub.add_parser('clean')
    clean_p.add_argument('--target', required=True, choices=('worktrees', 'tasks', 'plans'))
    clean_p.add_argument('--older-than', type=int, default=0)
    clean_p.add_argument('--apply', action='store_true')
    clean_p.add_argument('--approved', action='store_true')
    archive_p = sub.add_parser('archive')
    archive_p.add_argument('--older-than', type=int, default=30)
    a = parser.parse_args(argv)

    if a.action == 'scan':
        print(json.dumps(scan(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'clean':
        result = clean(a.target, a.older_than, a.apply, a.approved)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0 if result.get('ok') else 1
    if a.action == 'archive':
        print(json.dumps(archive(a.older_than), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
