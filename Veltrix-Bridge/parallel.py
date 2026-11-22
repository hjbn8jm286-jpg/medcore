#!/usr/bin/env python3
"""VELTRIX Parallel —— 三 AI 隔离 Worktree 并行开发。

  parallel.py run --project <name> --spec "sub1:AI1;sub2:AI2;sub3:AI3"
  每个子任务：独立 git worktree + 独立分支 → AI 生成文件 → 编译/测试 → 汇总

  parallel.py list --project <name>
  parallel.py clean --project <name>
"""
import argparse
import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import ai_hub
import factory

ROOT = Path.home() / 'Veltrix-Workspace' / 'factory'
WORKTREE_ROOT = Path.home() / 'Veltrix-Workspace' / 'worktrees'


MIN_LINES = 20


def _validate(filename, content, existing):
    """质量校验：拒绝重名、空文件、过短内容（避免 AI 产出无法集成的模块）。"""
    if filename in existing:
        return '与现有文件重名（疑似重复造轮子）'
    body = (content or '').strip()
    if not body:
        return '空文件'
    lines = [line for line in body.splitlines() if line.strip() and not line.strip().startswith('#')]
    if len(lines) < MIN_LINES:
        return '有效内容不足 %d 行（实际 %d 行）' % (MIN_LINES, len(lines))
    return ''


def now():
    return datetime.now(timezone.utc).isoformat()


def _git(path, *args):
    return subprocess.run(['git'] + list(args), cwd=path, capture_output=True, text=True, timeout=120)


def run(project, spec, timeout=240):
    """spec 形如 "hash:deepseek;verify:claude"，每个冒号分隔子任务与 AI。"""
    target = ROOT / project
    if not target.is_dir():
        raise ValueError('项目不存在：' + project)
    WORKTREE_ROOT.mkdir(parents=True, exist_ok=True, mode=0o700)
    entries = []
    for item in spec.split(';'):
        item = item.strip()
        if not item:
            continue
        parts = item.split(':')
        name = parts[0].strip()
        ai = (parts[1].strip() if len(parts) > 1 else 'deepseek') or 'deepseek'
        desc = ':'.join(parts[2:]).strip() if len(parts) > 2 else ''
        branch = 'ai/' + name
        worktree = WORKTREE_ROOT / (project + '-' + name)
        if worktree.exists():
            subprocess.run(['git', 'worktree', 'remove', '--force', str(worktree)],
                           cwd=target, capture_output=True)
        created = _git(target, 'worktree', 'add', '-b', branch, str(worktree))
        if created.returncode != 0:
            # 分支已存在则复用
            created = _git(target, 'worktree', 'add', str(worktree), branch)
        entry = {'subtask': name, 'ai': ai, 'branch': branch, 'worktree': str(worktree),
                 'created': created.returncode == 0}
        if not entry['created']:
            entry['error'] = (created.stderr or '')[:160]
            entries.append(entry)
            continue
        task_desc = desc or ('实现与「%s」相关的功能' % name)
        module = str(name).replace('-', '_') + '.py'
        prompt = (
            '为以下需求写一个 Python 模块：' + task_desc + chr(10) +
            '严格按以下格式输出，不要任何解释、不要推理过程：' + chr(10) +
            '```json' + chr(10) + '{"' + module + '": "完整源码"}' + chr(10) + '```' + chr(10) +
            '源码里只放标准库实现，不要写测试。'
        )
        task = ai_hub.new_adapter_task(ai, prompt, [], mode='read-only', timeout=timeout)
        result = ai_hub.run_adapter_task(task)
        files = factory._extract_files(result.get('output') or '') or {}
        written, rejected = [], []
        existing = {path.name for path in target.glob('*.py')}
        for filename, content in files.items():
            if not filename.endswith('.py'):
                continue
            problem = _validate(filename, content, existing)
            if problem:
                rejected.append({'file': filename, 'reason': problem})
                continue
            path = worktree / filename
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding='utf-8')
            written.append(filename)
        entry.update({'provider': result.get('provider'), 'status': result.get('status'),
                      'files': written, 'rejected': rejected})
        test = subprocess.run(['python3', '-m', 'py_compile'] + written, cwd=worktree,
                              capture_output=True, text=True, timeout=120) if written else None
        entry['compile_ok'] = bool(test and test.returncode == 0)
        if written:
            _git(worktree, 'add', '.')
            _git(worktree, '-c', 'user.email=ai@local', '-c', 'user.name=' + ai,
                 'commit', '-qm', 'ai: ' + name)
        entries.append(entry)
    ok = sum(1 for e in entries if e.get('compile_ok'))
    return {'project': project, 'at': now(), 'parallel': len(entries),
            'compiled': ok, 'entries': entries}


def list_worktrees(project):
    target = ROOT / project
    if not target.is_dir():
        raise ValueError('项目不存在：' + project)
    result = _git(target, 'worktree', 'list', '--porcelain')
    rows = [line[len('worktree '):] for line in (result.stdout or '').splitlines()
            if line.startswith('worktree ')]
    return {'project': project, 'worktrees': rows}


def clean(project):
    target = ROOT / project
    result = _git(target, 'worktree', 'list', '--porcelain')
    removed = []
    for line in (result.stdout or '').splitlines():
        if line.startswith('worktree ') and 'worktrees' in line:
            path = line[len('worktree '):]
            proc = subprocess.run(['git', 'worktree', 'remove', '--force', path], cwd=target,
                                  capture_output=True, text=True)
            removed.append({'path': path, 'ok': proc.returncode == 0})
    return {'project': project, 'removed': removed}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    ru = sub.add_parser('run')
    ru.add_argument('--project', required=True)
    ru.add_argument('--spec', required=True)
    li = sub.add_parser('list')
    li.add_argument('--project', required=True)
    cl = sub.add_parser('clean')
    cl.add_argument('--project', required=True)
    a = parser.parse_args(argv)
    if a.action == 'run':
        print(json.dumps(run(a.project, a.spec), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'list':
        print(json.dumps(list_worktrees(a.project), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'clean':
        print(json.dumps(clean(a.project), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
