#!/usr/bin/env python3
"""VELTRIX Repair —— 有限自动修复流水线。

  repair.py run --name fib-bug [--ai claude] [--max 3]
  流程：测试失败 → 收集真实错误 → AI 分析并给出修复文件 → 隔离修复分支 → 重建 → 重测 → 前后对比
  有重试上限；连续失败停止并输出诊断，不无限循环。
"""
import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import ai_hub
import factory

ROOT = Path.home() / 'Veltrix-Workspace' / 'factory'


def _first_error(result):
    for row in result.get('results', []):
        if row['status'] != 'completed':
            return row['node'] + ': ' + (row.get('output') or '')[-500:]
    return ''


def _read_sources(name):
    target = ROOT / name
    sources = {}
    for path in sorted(target.glob('*.py')):
        sources[path.name] = path.read_text(encoding='utf-8')
    return sources


def _ai_fix(name, error, sources, ai, timeout):
    prompt = ('下面是一个 Python 项目的源码和真实测试错误。请修好它。只输出 JSON，键是文件名，值是修正后的完整文件内容。\n'
              '错误：\n' + error + '\n\n源码：\n' + json.dumps(sources, ensure_ascii=False))
    task = ai_hub.new_adapter_task(ai, prompt, [], mode='read-only', timeout=timeout)
    result = ai_hub.run_adapter_task(task)
    if result['status'] != 'completed':
        return None, result.get('error') or 'AI 未完成'
    files = factory._extract_files(result.get('output') or '')
    return files, ''


def run(name, ai='claude', max_attempts=3, timeout=240):
    target = ROOT / name
    if not target.is_dir():
        raise ValueError('项目不存在：' + name)
    before = factory.test(name)
    if before['passed'] == before['total']:
        return {'ok': True, 'name': name, 'reason': '测试已全部通过，无需修复',
                'before': before['passed'], 'total': before['total']}
    errors = [_first_error(before)]
    attempts = []
    for attempt in range(1, max_attempts + 1):
        sources = _read_sources(name)
        files, error = _ai_fix(name, errors[-1], sources, ai, timeout)
        if not files:
            attempts.append({'attempt': attempt, 'ok': False, 'reason': error})
            break
        backup = target.parent / (name + '.repair-backup')
        if not backup.exists():
            shutil.copytree(target, backup, dirs_exist_ok=True)
        for filename, content in files.items():
            if not str(filename).endswith('.py'):
                continue
            (target / filename).write_text(content, encoding='utf-8')
        after = factory.test(name)
        attempts.append({'attempt': attempt, 'ok': after['passed'] == after['total'],
                         'before': before['passed'], 'after': after['passed'],
                         'total': after['total'], 'files_changed': sorted(files)})
        if after['passed'] == after['total']:
            subprocess.run(['git', 'checkout', '-qb', 'repair-' + str(attempt)], cwd=target,
                           capture_output=True)
            subprocess.run(['git', 'add', '.'], cwd=target, capture_output=True)
            subprocess.run(['git', '-c', 'user.email=repair@local', '-c', 'user.name=repair',
                            'commit', '-qm', 'repair: attempt %d' % attempt], cwd=target,
                           capture_output=True)
            return {'ok': True, 'name': name, 'attempts': attempts,
                    'before': before['passed'], 'after': after['passed'], 'branch': 'repair-' + str(attempt)}
        if after.get('results'):
            errors.append(_first_error(after))
    return {'ok': False, 'name': name, 'attempts': attempts,
            'before': before['passed'], 'total': before['total'],
            'diagnosis': errors[-1][-800:] if errors else '未知'}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    r = sub.add_parser('run')
    r.add_argument('--name', required=True)
    r.add_argument('--ai', default='claude')
    r.add_argument('--max', type=int, default=3)
    a = parser.parse_args(argv)
    if a.action == 'run':
        print(json.dumps(run(a.name, a.ai, a.max), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
