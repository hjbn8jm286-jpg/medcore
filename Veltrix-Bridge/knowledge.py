#!/usr/bin/env python3
"""VELTRIX Knowledge —— 统一项目知识模型（目标/决策/Git/检查点/AI 分工/测试/故障/恢复）。

  knowledge.py record --project <p> --kind goal|decision|git|checkpoint|ai|test|fault|recovery --summary "..."
  knowledge.py show --project <p>
  knowledge.py search --query "..."
  knowledge.py from-factory --name fib
安全：写入前检查是否含密钥/令牌模式，命中则拒绝。
"""
import argparse
import json
import re
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

STORE = Path.home() / 'Veltrix-Workspace' / 'knowledge'
KINDS = ('goal', 'decision', 'git', 'checkpoint', 'ai', 'test', 'fault', 'recovery')
SECRET_PATTERNS = [
    re.compile(r'sk-[A-Za-z0-9_-]{16,}'),
    re.compile(r'(?i)api[_-]?key\s*[:=]\s*\S{8,}'),
    re.compile(r'(?i)password\s*[:=]\s*\S{4,}'),
    re.compile(r'(?i)bearer\s+[A-Za-z0-9._-]{20,}'),
]


def now():
    return datetime.now(timezone.utc).isoformat()


def _path(project):
    return STORE / (re.sub(r'[^A-Za-z0-9_.-]', '_', project) + '.json')


def load(project):
    path = _path(project)
    if path.is_file():
        try:
            return json.loads(path.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'project': project, 'entries': []}


def _has_secret(text):
    return any(pattern.search(text or '') for pattern in SECRET_PATTERNS)


def record(project, kind, summary, meta=None):
    if kind not in KINDS:
        raise ValueError('未知类型：' + kind + '（可用：' + ', '.join(KINDS) + '）')
    if _has_secret(summary):
        raise ValueError('内容疑似含密钥/令牌，拒绝写入（普通记忆不得保存密钥）')
    doc = load(project)
    entry = {'id': uuid.uuid4().hex[:8], 'kind': kind, 'summary': summary[:2000],
             'at': now(), 'meta': meta or {}}
    doc['entries'].append(entry)
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    _path(project).write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'project': project, 'entry': entry['id'], 'kind': kind, 'total': len(doc['entries'])}


def show(project):
    doc = load(project)
    by_kind = {}
    for entry in doc['entries']:
        by_kind.setdefault(entry['kind'], 0)
        by_kind[entry['kind']] += 1
    return {'project': project, 'total': len(doc['entries']), 'by_kind': by_kind,
            'entries': doc['entries'][-20:]}


def search(query, limit=20):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for path in STORE.glob('*.json'):
        try:
            doc = json.loads(path.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            continue
        for entry in doc.get('entries', []):
            if query.lower() in (entry.get('summary') or '').lower():
                rows.append({'project': doc.get('project'), 'kind': entry.get('kind'),
                             'summary': entry.get('summary')[:160], 'at': entry.get('at')})
    return {'query': query, 'count': len(rows), 'results': rows[-limit:]}


def from_factory(name):
    """从 factory 项目自动采集知识：需求、Git 提交、测试结果。"""
    root = Path.home() / 'Veltrix-Workspace' / 'factory' / name
    if not root.is_dir():
        raise ValueError('项目不存在：' + name)
    project = 'factory/' + name
    added = []
    requirement = root / 'REQUIREMENT.md'
    if requirement.is_file():
        added.append(record(project, 'goal', requirement.read_text(encoding='utf-8')[:1500])['entry'])
    commit = subprocess.run(['git', 'rev-parse', '--short', 'HEAD'], cwd=root,
                            capture_output=True, text=True).stdout.strip()
    if commit:
        added.append(record(project, 'git', 'commit ' + commit)['entry'])
    main_file = root / 'main.py'
    if main_file.is_file():
        added.append(record(project, 'ai', 'main.py 由 AI 生成 / 修复，%d 字节' % main_file.stat().st_size)['entry'])
    return {'project': project, 'added': added, 'total': len(load(project)['entries'])}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    rc = sub.add_parser('record')
    rc.add_argument('--project', required=True)
    rc.add_argument('--kind', required=True)
    rc.add_argument('--summary', required=True)
    sh = sub.add_parser('show')
    sh.add_argument('--project', required=True)
    se = sub.add_parser('search')
    se.add_argument('--query', required=True)
    ff = sub.add_parser('from-factory')
    ff.add_argument('--name', required=True)
    a = parser.parse_args(argv)
    if a.action == 'record':
        print(json.dumps(record(a.project, a.kind, a.summary), ensure_ascii=False))
        return 0
    if a.action == 'show':
        print(json.dumps(show(a.project), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'search':
        print(json.dumps(search(a.query), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'from-factory':
        print(json.dumps(from_factory(a.name), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
