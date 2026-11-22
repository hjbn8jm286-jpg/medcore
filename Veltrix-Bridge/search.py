#!/usr/bin/env python3
"""VELTRIX Search —— 代码/知识检索（本地真实搜索，不依赖外部服务）。

CLI：
  search.py find --query "classify_error" [--dir <path>] [--limit 20]
"""
import argparse
import json
import re
import sys
from pathlib import Path

DEFAULT_DIR = Path.home() / 'Documents/ChatGPT/MedCore'
SKIP = {'.git', 'node_modules', '__pycache__', '.build', '.swiftpm', '.DS_Store'}
EXTS = ('.py', '.swift', '.sh', '.js', '.ts', '.md', '.yml', '.yaml', '.json', '.txt')


def find(query, root, limit=20):
    pattern = re.compile(query)
    hits = []
    for path in Path(root).rglob('*'):
        if not path.is_file() or path.suffix not in EXTS:
            continue
        if any(part in SKIP for part in path.parts):
            continue
        try:
            text = path.read_text(encoding='utf-8', errors='ignore')
        except OSError:
            continue
        for number, line in enumerate(text.splitlines(), 1):
            if pattern.search(line):
                hits.append({'file': str(path), 'line': number, 'text': line.strip()[:160]})
                if len(hits) >= limit:
                    return hits
    return hits


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    find_p = sub.add_parser('find')
    find_p.add_argument('--query', required=True)
    find_p.add_argument('--dir', default=str(DEFAULT_DIR))
    find_p.add_argument('--limit', type=int, default=20)
    a = parser.parse_args(argv)
    if a.action == 'find':
        hits = find(a.query, a.dir, a.limit)
        print(json.dumps({'query': a.query, 'count': len(hits), 'hits': hits},
                         ensure_ascii=False, indent=2))
        return 0 if hits else 1


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, re.error) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
