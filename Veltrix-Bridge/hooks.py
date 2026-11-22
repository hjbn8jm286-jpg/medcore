#!/usr/bin/env python3
"""VELTRIX Hooks —— 确定性事件自动化。

钩子配置：~/Veltrix-Workspace/configs/hooks.json，形如
  {"task.end": ["echo done"], "task.fail": ["echo failed"]}
emit 事件时按顺序执行匹配命令，结果写入审计日志 reports/audit.jsonl。

CLI：
  hooks.py list
  hooks.py add --event task.end --command "echo done"
  hooks.py emit task.end --data '{"task":"abc"}'
"""
import argparse
import json
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
HOOKS = ROOT / 'configs' / 'hooks.json'
AUDIT = ROOT / 'reports' / 'audit.jsonl'


def now():
    return datetime.now(timezone.utc).isoformat()


def load():
    if HOOKS.is_file():
        try:
            return json.loads(HOOKS.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {}


def save(hooks):
    HOOKS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    HOOKS.write_text(json.dumps(hooks, ensure_ascii=False, indent=2), encoding='utf-8')


def audit(record):
    AUDIT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with AUDIT.open('a', encoding='utf-8') as handle:
        handle.write(json.dumps(record, ensure_ascii=False) + '\n')


def emit(event, data=None):
    hooks = load()
    commands = hooks.get(event, [])
    results = []
    for command in commands:
        try:
            proc = subprocess.run(['/bin/zsh', '-f', '-c', command],
                                  capture_output=True, text=True, timeout=60)
            results.append({'command': command, 'exit_code': proc.returncode,
                            'output': (proc.stdout + proc.stderr)[:1000]})
        except (OSError, subprocess.SubprocessError) as exc:
            results.append({'command': command, 'exit_code': None, 'error': str(exc)})
    record = {'time': now(), 'id': uuid.uuid4().hex[:12], 'kind': 'hook',
              'event': event, 'data': data, 'results': results}
    audit(record)
    return record


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('list')
    add_p = sub.add_parser('add')
    add_p.add_argument('--event', required=True)
    add_p.add_argument('--command', required=True)
    emit_p = sub.add_parser('emit')
    emit_p.add_argument('event')
    emit_p.add_argument('--data', default='{}')
    a = parser.parse_args(argv)

    if a.action == 'list':
        print(json.dumps(load(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'add':
        hooks = load()
        hooks.setdefault(a.event, []).append(a.command)
        save(hooks)
        print(json.dumps({'event': a.event, 'command': a.command}, ensure_ascii=False))
        return 0
    if a.action == 'emit':
        try:
            data = json.loads(a.data)
        except ValueError:
            data = {'raw': a.data}
        record = emit(a.event, data)
        print(json.dumps(record, ensure_ascii=False, indent=2))
        return 0 if all(r.get('exit_code') == 0 for r in record['results']) else 1


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
