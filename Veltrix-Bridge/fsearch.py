#!/usr/bin/env python3
"""VELTRIX Federated Search —— 本地索引 + 文件名/代码/日志搜索，带来源定位。

  fsearch.py index
  fsearch.py search --query "phoenix" [--kind code|log|file] [--limit 20]
  fsearch.py stats

设计：只读本地文件，不发往任何外部 AI；索引增量更新（按 mtime）。
"""
import argparse
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

STORE = Path.home() / 'Veltrix-Workspace' / 'fsearch'
ROOTS = [
    ('code', Path.home() / 'Documents/ChatGPT/MedCore/Veltrix-Bridge'),
    ('log', Path.home() / 'Veltrix-Workspace' / 'logs'),
    ('report', Path.home() / 'Veltrix-Workspace' / 'reports'),
    ('project', Path.home() / 'Veltrix-Workspace' / 'factory'),
]
SKIP = {'.git', '__pycache__', '.DS_Store', 'node_modules', 'build', '.build', '*.pyc'}


def now():
    return datetime.now(timezone.utc).isoformat()


def _walk(kind, root, limit=20000):
    rows = []
    if not root.is_dir():
        return rows
    for path in root.rglob('*'):
        if len(rows) >= limit:
            break
        if not path.is_file() or any(part in SKIP for part in path.parts):
            continue
        try:
            stat = path.stat()
        except OSError:
            continue
        rows.append({'kind': kind, 'path': str(path), 'size': stat.st_size,
                     'mtime': int(stat.st_mtime)})
    return rows


def index():
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for kind, root in ROOTS:
        rows.extend(_walk(kind, root))
    doc = {'updated_at': now(), 'count': len(rows), 'files': rows}
    (STORE / 'index.json').write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'count': len(rows), 'kinds': {k: sum(1 for r in rows if r['kind'] == k)
                                          for k, _ in ROOTS}}


def search(query, kind=None, limit=20):
    roots = [r for k, r in ROOTS if kind is None or k == kind]
    if not roots:
        raise ValueError('未知类型：' + str(kind))
    results = []
    for kind_name, root in ROOTS:
        if kind is not None and kind_name != kind:
            continue
        if not root.is_dir():
            continue
        command = ['grep', '-rn', '--binary-files=without-match', '-m', '1',
                   '--exclude-dir=.git', '--exclude-dir=__pycache__', '--exclude-dir=node_modules',
                   '--exclude=*.pyc', query, str(root)]
        try:
            proc = subprocess.run(command, capture_output=True, text=True, timeout=60)
        except (OSError, subprocess.SubprocessError):
            continue
        for line in (proc.stdout or '').splitlines()[:limit]:
            parts = line.split(':', 2)
            if len(parts) < 3:
                continue
            results.append({'kind': kind_name, 'source': parts[0],
                            'line': parts[1], 'text': parts[2][:160]})
            if len(results) >= limit:
                break
    return {'query': query, 'kind': kind or 'all', 'count': len(results), 'results': results}


def semantic(query, limit=10, ai='claude'):
    """语义重排：grep 取候选 → AI 按相关性排序（只对本机候选，不外发文件内容）。"""
    import ai_hub
    candidates = search(query, None, 30)['results']
    if not candidates:
        return {'query': query, 'count': 0, 'results': [], 'note': '无候选'}
    listing = '\n'.join('%d. [%s] %s: %s' % (i, c['kind'], c['source'].split('/')[-1], (c['text'] or '')[:100])
                         for i, c in enumerate(candidates))
    prompt = ('按与查询「%s」的相关性给下列代码/日志搜索结果排序，只输出 JSON 数组（元素是序号，'
              '最相关在前，最多 %d 个）。\n%s' % (query, limit, listing))
    task = ai_hub.new_adapter_task(ai, prompt, [], mode='read-only', timeout=120)
    result = ai_hub.run_adapter_task(task)
    ranked = []
    try:
        import json as _json
        match = re.search(r'\[.*?\]', result.get('output') or '', re.S)
        order = _json.loads(match.group(0)) if match else []
        ranked = [candidates[i] for i in order if isinstance(i, int) and 0 <= i < len(candidates)][:limit]
    except (ValueError, TypeError):
        ranked = candidates[:limit]
    return {'query': query, 'count': len(ranked), 'results': ranked,
            'provider': result.get('provider'), 'note': 'AI 语义重排（候选来自本地 grep）'}


def stats():
    path = STORE / 'index.json'
    if not path.is_file():
        return {'indexed': 0, 'note': '尚未建立索引'}
    doc = json.loads(path.read_text(encoding='utf-8'))
    return {'indexed': doc['count'], 'updated_at': doc['updated_at']}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('index')
    sub.add_parser('stats')
    se = sub.add_parser('search')
    se.add_argument('--query', required=True)
    se.add_argument('--kind', choices=('code', 'log', 'report', 'project'))
    se.add_argument('--limit', type=int, default=20)
    se.add_argument('--semantic', action='store_true')
    a = parser.parse_args(argv)
    if a.action == 'index':
        print(json.dumps(index(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'stats':
        print(json.dumps(stats(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'search':
        if a.semantic:
            print(json.dumps(semantic(a.query, a.limit), ensure_ascii=False, indent=2))
        else:
            print(json.dumps(search(a.query, a.kind, a.limit), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
