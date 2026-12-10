#!/usr/bin/env python3
"""VELTRIX Compatibility —— 跨系统构建/测试结果对比。

只统计真实执行结果；不生成任何性能数据。
CLI：
  compat.py compare --type python --command "python3 -V" [--save]
  compat.py report --id <id>
  compat.py list
"""
import argparse
import json
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import buildmatrix
import nodes

STORE = Path.home() / 'Veltrix-Workspace' / 'compat'


def now():
    return datetime.now(timezone.utc).isoformat()


def classify(output, status):
    text = (output or '').lower()
    if status == 'completed':
        return None
    if 'xcode-select' in text:
        return 'missing_xcode_clt'
    if 'command not found' in text or 'not found' in text:
        return 'missing_toolchain'
    if 'permission denied' in text:
        return 'permission'
    if 'no such file' in text:
        return 'missing_file'
    return 'other_error'


def compare(project_type, command, timeout=120):
    matrix = buildmatrix.plan(project_type)
    rows = []
    for item in matrix['native']:
        result = nodes.exec_command(item['node'], command, timeout=timeout)
        output = result.get('output') or ''
        rows.append({'node': item['node'], 'arch': item.get('arch'), 'os': item.get('os'),
                     'status': result['status'], 'exit': result.get('exit_code'),
                     'error_class': classify(output, result['status']),
                     'output': output[-300:]})
    ok = sum(1 for row in rows if row['status'] == 'completed')
    return {'project_type': project_type, 'command': command,
            'results': rows,
            'success_rate': round(ok / len(rows) * 100) if rows else 0,
            'platform_errors': [{'node': row['node'], 'class': row['error_class']}
                                for row in rows if row['error_class']],
            'note': '只统计真实执行结果；未测量任何性能数据'}


def save(report):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    report_id = uuid.uuid4().hex
    payload = {'id': report_id, 'created_at': now(), **report}
    (STORE / (report_id + '.json')).write_text(json.dumps(payload, ensure_ascii=False, indent=2),
                                               encoding='utf-8')
    return payload


def load(report_id):
    matches = [p for p in STORE.glob('*.json') if p.stem.startswith(report_id)]
    if len(matches) != 1:
        raise ValueError('报告不存在或不唯一：' + report_id)
    return json.loads(matches[0].read_text(encoding='utf-8'))


def list_reports():
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for path in sorted(STORE.glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:20]:
        try:
            data = json.loads(path.read_text(encoding='utf-8'))
            rows.append({'id': data['id'][:8], 'type': data.get('project_type'),
                         'command': data.get('command'), 'success_rate': data.get('success_rate'),
                         'created_at': data.get('created_at')})
        except (OSError, ValueError):
            continue
    return {'reports': rows}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    cmp_p = sub.add_parser('compare')
    cmp_p.add_argument('--type', required=True, choices=list(buildmatrix.TOOL_FOR))
    cmp_p.add_argument('--command', required=True)
    cmp_p.add_argument('--timeout', type=int, default=120)
    cmp_p.add_argument('--save', action='store_true')
    rep_p = sub.add_parser('report')
    rep_p.add_argument('--id', required=True)
    sub.add_parser('list')
    a = parser.parse_args(argv)

    if a.action == 'compare':
        report = compare(a.type, a.command, a.timeout)
        if a.save:
            report = save(report)
        print(json.dumps(report, ensure_ascii=False, indent=2))
        return 0
    if a.action == 'report':
        print(json.dumps(load(a.id), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'list':
        print(json.dumps(list_reports(), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
