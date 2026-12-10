#!/usr/bin/env python3
"""VELTRIX MedCore —— 把 MedCore 题库接入 VELTRIX 索引与知识。

  medcore.py index                      # 读 MedCore SQLite，落本地索引
  medcore.py search --query 膝关节
  medcore.py stats
  medcore.py push-notion                # 把概览推到 Notion
只读：不写入 MedCore 的数据库。
"""
import argparse
import json
import sqlite3
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import nodes

APP_DATA = Path.home() / 'Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCore'
BUNDLED = Path.home() / 'Documents/ChatGPT/MedCore/Sources/MedCoreCore/BundledContent/AnatomyApplied.sqlite'


def discover():
    """自动发现题库：优先 App 容器里的 package-*.sqlite，兜底 BundledContent。"""
    packages = sorted(APP_DATA.glob('package-*.sqlite')) if APP_DATA.is_dir() else []
    if packages:
        return packages
    return [BUNDLED] if BUNDLED.is_file() else []
STORE = Path.home() / 'Veltrix-Workspace' / 'medcore' / 'index.json'


def now():
    return datetime.now(timezone.utc).isoformat()


def index(db=None):
    sources = [Path(db)] if db else discover()
    if not sources:
        raise ValueError('未找到 MedCore 题库（容器或 BundledContent）')
    rows = []
    per_source = []
    for source in sources:
        try:
            con = sqlite3.connect('file:%s?mode=ro' % source, uri=True)
            con.row_factory = sqlite3.Row
            count = 0
            for row in con.execute('SELECT * FROM questions'):
                item = {key: row[key] for key in row.keys()}
                item['package'] = source.name
                try:
                    item['options_list'] = json.loads(item.get('options') or '[]')
                except (ValueError, TypeError):
                    item['options_list'] = []
                rows.append(item)
                count += 1
            con.close()
            per_source.append({'package': source.name[:40], 'questions': count})
        except sqlite3.Error as exc:
            per_source.append({'package': source.name[:40], 'error': str(exc)[:80]})
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    doc = {'updated_at': now(), 'sources': per_source, 'count': len(rows), 'questions': rows}
    STORE.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    books = {}
    for row in rows:
        books[row.get('textbook')] = books.get(row.get('textbook'), 0) + 1
    return {'count': len(rows), 'packages': len(per_source), 'textbooks': books,
            'path': str(STORE)}


def _load():
    if not STORE.is_file():
        return {'questions': [], 'count': 0}
    return json.loads(STORE.read_text(encoding='utf-8'))


def search(query, limit=10):
    doc = _load()
    needle = (query or '').lower()
    rows = []
    for row in doc.get('questions', []):
        haystack = ' '.join(str(row.get(k) or '') for k in
                            ('prompt', 'knowledge', 'chapter', 'explanation', 'textbook')).lower()
        if needle in haystack:
            rows.append({'id': row.get('id'), 'textbook': row.get('textbook'),
                         'chapter': row.get('chapter'), 'knowledge': row.get('knowledge'),
                         'prompt': (row.get('prompt') or '')[:100]})
            if len(rows) >= limit:
                break
    return {'query': query, 'count': len(rows), 'results': rows}


def stats():
    doc = _load()
    books = {}
    chapters = {}
    for row in doc.get('questions', []):
        books[row.get('textbook')] = books.get(row.get('textbook'), 0) + 1
        chapters[row.get('chapter')] = chapters.get(row.get('chapter'), 0) + 1
    return {'count': doc.get('count', 0), 'updated_at': doc.get('updated_at'),
            'textbooks': books, 'chapters': chapters}


APP = Path('/Applications/MedCore.app')
CONTAINER = Path.home() / 'Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCore'


def _find_app():
    """按优先级找 MedCore.app：/Applications → ~/Applications 备份 → macos-vm。"""
    candidates = [APP]
    backups = Path.home() / 'Applications' / 'MedCore-backups'
    if backups.is_dir():
        candidates.extend(sorted(backups.glob('*/MedCore.app'), key=lambda p: p.stat().st_mtime, reverse=True))
    for path in candidates:
        if path.is_dir():
            return path, 'local'
    # 兜底：macOS 虚拟机里的安装
    try:
        result = nodes.exec_command('macos-vm', 'ls -d /Applications/MedCore.app 2>/dev/null', timeout=20)
        if '/Applications/MedCore.app' in (result.get('output') or ''):
            return Path('/Applications/MedCore.app'), 'macos-vm'
    except (OSError, ValueError):
        pass
    return None, None


def _app_version(path):
    if not path:
        return None
    plist = path / 'Contents/Info.plist'
    if not plist.is_file():
        return None
    try:
        import plistlib
        data = plistlib.load(open(plist, 'rb'))
        return data.get('CFBundleShortVersionString') or data.get('CFBundleVersion')
    except (OSError, ValueError):
        return None


def _personal_stats():
    """只读打开私人库，统计答题/错题/笔记。"""
    path = CONTAINER / 'private-v2.sqlite'
    if not path.is_file():
        return None
    rows = {}
    try:
        con = sqlite3.connect('file:%s?mode=ro' % path, uri=True)
        for table in ('attempts', 'mistakes', 'private_knowledge', 'outbox',
                      'installed_packages', 'study_topic'):
            try:
                rows[table] = con.execute('SELECT count(*) FROM "%s"' % table).fetchone()[0]
            except sqlite3.Error:
                continue
        con.close()
    except sqlite3.Error as exc:
        return {'error': str(exc)[:100]}
    return rows


def _build_status():
    """fedora 上的 MedCore Linux 构建状态（只读 ps / ls）。"""
    try:
        result = nodes.exec_command('fedora', 'ps -Ao comm= | grep -cx swiftc; ls -d ~/medcore-linux 2>/dev/null | wc -l', timeout=20)
        out = (result.get('output') or '').strip().splitlines()
        builds = int(out[0].strip()) if out and out[0].strip().isdigit() else 0
        has_src = bool(out[1].strip().isdigit() and int(out[1].strip()) > 0) if len(out) > 1 else False
        return {'node': 'fedora', 'swiftc_processes': builds, 'source_present': has_src,
                'building': builds > 0}
    except (OSError, ValueError) as exc:
        return {'error': str(exc)[:100]}


def status():
    """MedCore 只读状态汇总（不修改 MedCore 的任何文件）。"""
    doc = _load()
    books = {}
    for row in doc.get('questions', []):
        books[row.get('textbook')] = books.get(row.get('textbook'), 0) + 1
    app_path, app_where = _find_app()
    return {'app': {'path': str(app_path) if app_path else None,
                    'installed': bool(app_path), 'where': app_where,
                    'version': _app_version(app_path)},
            'question_index': {'count': doc.get('count', 0), 'updated_at': doc.get('updated_at'),
                               'textbooks': books},
            'personal': _personal_stats(),
            'build': _build_status(),
            'readonly': True,
            'note': '全部只读：不写入 MedCore 的源码、数据库或配置'}


def push_notion(limit=8):
    """把题库概览 + 前几道题推到 Notion（用已有的 notion 页面）。"""
    import notion
    doc = _load()
    rows = doc.get('questions', [])[:limit]
    if not rows:
        return {'pushed': 0, 'note': '索引为空，先运行 index'}
    children = [{'object': 'block', 'type': 'heading_2',
                 'heading_2': {'rich_text': [{'type': 'text',
                                              'text': {'content': 'MedCore 题库概览（%d 题）' % doc.get('count', 0)}}]}}]
    for row in rows:
        text = '【%s/%s】%s' % (row.get('textbook'), row.get('chapter'),
                               (row.get('prompt') or '')[:120])
        children.append({'object': 'block', 'type': 'bulleted_list_item',
                         'bulleted_list_item': {'rich_text': [{'type': 'text', 'text': {'content': text[:1900]}}]}})
    cfg = notion._config()
    page_id = cfg.get('page_id')
    if not page_id:
        raise ValueError('未设置 Notion 页面')
    result = notion._call('PATCH', '/blocks/%s/children' % page_id, {'children': children})
    return {'pushed': len(children), 'ok': bool(result.get('results'))}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('index')
    sub.add_parser('stats')
    sub.add_parser('status')
    sub.add_parser('push-notion')
    se = sub.add_parser('search')
    se.add_argument('--query', required=True)
    se.add_argument('--limit', type=int, default=10)
    a = parser.parse_args(argv)
    if a.action == 'index':
        print(json.dumps(index(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'stats':
        print(json.dumps(stats(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'search':
        print(json.dumps(search(a.query, a.limit), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'push-notion':
        print(json.dumps(push_notion(), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, sqlite3.Error) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
