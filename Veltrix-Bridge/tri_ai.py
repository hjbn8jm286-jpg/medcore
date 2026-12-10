#!/usr/bin/env python3
"""Tri-AI 适配器入口。实现位于 ai_hub.py 的 Provider，不另起队列。

Codex：Mac 官方 CLI（exec/review）与现有 Windows Codex 路径。
Grok Bot 与 DeepSeek Harness：仅人工交接，不读取令牌，不伪造自动调用。
"""
import argparse
import json
import sys
from pathlib import Path

import ai_hub as hub

ROOT = hub.ROOT
STATE_DIR = hub.STATE_DIR
WORK_ROOT = hub.WORK_ROOT
PROVIDERS = hub.ADAPTERS_BY_ID
STATUSES = hub.STATUSES


def read_text(path):
    return hub.read_text(Path(path))


def new_task(provider, objective, files, route=None, mode='read-only', timeout=300):
    return hub.new_adapter_task(provider, objective, files, route=route, mode=mode, timeout=timeout)


def task_path(task_id):
    return hub.task_path(task_id)


def save_task(task):
    return hub.save_adapter_task(task)


def load_task(task_id):
    return hub.load_adapter_task(task_id)


def run_task(task, runner=None, approve=None, confirm_effects=False, mac_action='exec'):
    kwargs = dict(approve=approve, confirm_effects=confirm_effects, mac_action=mac_action)
    if runner is not None:
        kwargs['runner'] = runner
    return hub.run_adapter_task(task, **kwargs)


def cancel_task(task_id):
    return hub.cancel_adapter_task(task_id)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('status')
    sub.add_parser('providers')
    sub.add_parser('summary')
    run = sub.add_parser('run')
    run.add_argument('--provider', choices=sorted(PROVIDERS), required=True)
    run.add_argument('--objective', required=True)
    run.add_argument('--files', nargs='*', type=Path, default=[])
    run.add_argument('--mode', choices=['read-only', 'workspace-write'], default='read-only')
    run.add_argument('--timeout', type=int, default=300)
    run.add_argument('--route', choices=['mac-cli', 'windows', 'handoff'])
    run.add_argument('--approve')
    run.add_argument('--confirm-effects', action='store_true')
    run.add_argument('--mac-action', choices=['exec', 'review'], default='exec')
    cancel = sub.add_parser('cancel')
    cancel.add_argument('--id', required=True)
    report = sub.add_parser('report')
    report.add_argument('--id', required=True)
    args = parser.parse_args(argv)

    if args.action in ('status', 'providers', 'summary'):
        rows = [p.describe() for p in PROVIDERS.values()]
        if args.action == 'providers':
            print(json.dumps(rows, ensure_ascii=False, indent=2))
            return 0
        tasks = []
        if STATE_DIR.is_dir():
            for path in sorted(STATE_DIR.glob('*.json'), key=lambda item: item.stat().st_mtime, reverse=True)[:50]:
                try:
                    tasks.append(json.loads(path.read_text(encoding='utf-8')))
                except (OSError, ValueError):
                    continue
        if args.action == 'summary':
            tasks = [{'id': t['id'], 'objective': t.get('objective', ''),
                      'provider': t.get('provider'), 'requested_provider': t.get('requested_provider'),
                      'fallback': t.get('fallback'), 'status': t['status'],
                      'finished_at': t.get('finished_at')} for t in tasks]
        print(json.dumps({'providers': rows, 'tasks': tasks}, ensure_ascii=False, indent=2))
        return 0

    if args.action == 'run':
        for path in args.files:
            read_text(path)
        task = new_task(args.provider, args.objective, args.files, route=args.route,
                        mode=args.mode, timeout=args.timeout)
        task = run_task(task, approve=args.approve, confirm_effects=args.confirm_effects,
                        mac_action=args.mac_action)
        print(json.dumps({
            'task_id': task['id'],
            'requested_provider': task.get('requested_provider'),
            'provider': task['provider'],
            'route': task.get('route'),
            'fallback': task.get('fallback'),
            'status': task['status'],
            'error': task['error'],
            'exit_code': task['exit_code'],
            'output': task['output'],
            'duration_ms': task['duration_ms'],
            'report': str(task_path(task['id'])),
        }, ensure_ascii=False, indent=2))
        return 0 if task['status'] == 'completed' else 1

    if args.action == 'cancel':
        task = cancel_task(args.id)
        print(json.dumps({'id': task['id'], 'status': task['status']}, ensure_ascii=False))
        return 0

    if args.action == 'report':
        print(json.dumps(load_task(args.id), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, RuntimeError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
