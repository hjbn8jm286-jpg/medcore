#!/usr/bin/env python3
"""VELTRIX Search —— 代码/符号/记忆检索（本地索引，供任务恢复加载相关上下文）。

CLI：
  search.py index [--root <dir>] [--limit 5000]
  search.py find --query "classify_error" [--root <dir>] [--limit 20]
  search.py context --query "除零" [--root <dir>]
"""
import argparse
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
INDEX = ROOT / 'search' / 'index.json'
DEFAULT_ROOT = Path.home() / 'Documents/ChatGPT/MedCore/Veltrix-Bridge'
SKIP = {'.git', 'node_modules', '__pycache__', '.build', '.swiftpm', '.DS_Store'}
EXTS = ('.py', '.swift', '.sh', '.js', '.ts', '.md', '.yml', '.yaml', '.json', '.txt')
SYMBOL = re.compile(r'^\s*(?:def|class|func|struct|enum|function)\s+([A-Za-z_][A-Za-z0-9_]*)')


def now():
    return datetime.now(timezone.utc).isoformat()


def build_index(root, limit=5000):
    files, symbols = [], []
    for path in Path(root).rglob('*'):
        if not path.is_file() or path.suffix not in EXTS:
            continue
        if any(part in SKIP for part in path.parts):
            continue
        files.append(str(path))
        try:
            for number, line in enumerate(path.read_text(encoding='utf-8', errors='ignore').splitlines(), 1):
                match = SYMBOL.match(line)
                if match:
                    symbols.append({'symbol': match.group(1), 'file': str(path), 'line': number})
        except OSError:
            continue
        if len(files) >= limit:
            break
    doc = {'root': str(root), 'built_at': now(), 'files': files, 'symbols': symbols}
    INDEX.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    INDEX.write_text(json.dumps(doc, ensure_ascii=False), encoding='utf-8')
    return {'root': doc['root'], 'files': len(files), 'symbols': len(symbols)}


def load():
    if INDEX.is_file():
        try:
            return json.loads(INDEX.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return None


def find(query, root, limit=20):
    pattern = re.compile(query, re.I)
    hits = []
    for path in Path(root).rglob('*'):
        if not path.is_file() or path.suffix not in EXTS:
            continue
        if any(part in SKIP for part in path.parts):
            continue
        try:
            for number, line in enumerate(path.read_text(encoding='utf-8', errors='ignore').splitlines(), 1):
                if pattern.search(line):
                    hits.append({'file': str(path), 'line': number, 'text': line.strip()[:160]})
                    if len(hits) >= limit:
                        return hits
        except OSError:
            continue
    return hits


def context(query, root):
    """相关上下文：索引符号 + 文件命中 + 记忆命中，供任务恢复使用。"""
    doc = load()
    index_hits = []
    if doc:
        pattern = re.compile(query, re.I)
        index_hits = [s for s in doc.get('symbols', []) if pattern.search(s['symbol'])][:10]
    file_hits = find(query, root, limit=10)
    memory_hits = []
    try:
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        import memory
        memory_hits = [{'id': h['id'], 'section': h['section'], 'text': h.get('text', '')[:120]}
                       for h in memory.search(query)]
    except (ImportError, OSError, ValueError):
        memory_hits = []
    return {'query': query, 'symbols': index_hits, 'files': file_hits, 'memory': memory_hits}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    idx = sub.add_parser('index')
    idx.add_argument('--root', default=str(DEFAULT_ROOT))
    idx.add_argument('--limit', type=int, default=5000)
    find_p = sub.add_parser('find')
    find_p.add_argument('--query', required=True)
    find_p.add_argument('--root', default=str(DEFAULT_ROOT))
    find_p.add_argument('--limit', type=int, default=20)
    ctx = sub.add_parser('context')
    ctx.add_argument('--query', required=True)
    ctx.add_argument('--root', default=str(DEFAULT_ROOT))
    a = parser.parse_args(argv)

    if a.action == 'index':
        print(json.dumps(build_index(a.root, a.limit), ensure_ascii=False))
        return 0
    if a.action == 'find':
        hits = find(a.query, a.root, a.limit)
        print(json.dumps({'query': a.query, 'count': len(hits), 'hits': hits},
                         ensure_ascii=False, indent=2))
        return 0 if hits else 1
    if a.action == 'context':
        result = context(a.query, a.root)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, re.error) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
