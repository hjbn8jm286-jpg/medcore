#!/usr/bin/env python3
"""VELTRIX Memory —— 三 AI 共享项目记忆（项目/来源/版本/历史/冲突/检索）。

七分区：goal / decisions / versions / progress / failures / evidence / todos
每条记录带 project、source（codex|deepseek|claude|user）、version、time、history。
写入前扫描凭据，拒绝密码、私钥、API Key 等秘密。

CLI：
  memory.py add --section decisions --text "..." [--project P] [--source claude] [--version 2]
  memory.py search --query "UTM" [--project P]
  memory.py update --id <id> --text "..." [--source codex]
  memory.py conflicts
  memory.py history --id <id>
  memory.py list [--section S] / show / remove --id
"""
import argparse
import json
import re
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STORE = ROOT / 'memory' / 'project.json'
SECTIONS = ('goal', 'decisions', 'versions', 'progress', 'failures', 'evidence', 'todos')
SOURCES = ('codex', 'deepseek', 'claude', 'user', 'system')
SECRET_PATTERNS = (
    r'-----BEGIN [^-]*PRIVATE KEY-----',
    r'(?i)\bapi[-_]?key\s*[:=]\s*\S{16,}',
    r'(?i)\bpassword\s*[:=]\s*\S{6,}',
    r'(?i)\bbearer\s+[A-Za-z0-9._~-]{20,}',
    r'\bsk-[A-Za-z0-9_-]{20,}',
)


def now():
    return datetime.now(timezone.utc).isoformat()


def load():
    if STORE.is_file():
        try:
            doc = json.loads(STORE.read_text(encoding='utf-8'))
            doc.setdefault('sections', {s: [] for s in SECTIONS})
            for section in SECTIONS:
                doc['sections'].setdefault(section, [])
            return doc
        except (OSError, ValueError):
            pass
    return {'created_at': now(), 'updated_at': None,
            'sections': {section: [] for section in SECTIONS}}


def save(doc):
    doc['updated_at'] = now()
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = STORE.with_name(STORE.name + '.' + uuid.uuid4().hex + '.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    tmp.replace(STORE)


def secret_hit(text):
    return any(re.search(pattern, text) for pattern in SECRET_PATTERNS)


def add(section, text, project='default', source='user', version='1'):
    if section not in SECTIONS:
        raise ValueError('未知分区：' + section)
    if source not in SOURCES:
        raise ValueError('未知来源：' + source)
    if secret_hit(text):
        raise ValueError('内容疑似含秘密凭据，拒绝写入记忆库；请脱敏后再存')
    doc = load()
    entry = {'id': uuid.uuid4().hex[:12], 'project': project, 'source': source,
             'version': str(version), 'time': now(), 'text': text, 'history': []}
    doc['sections'][section].append(entry)
    save(doc)
    return entry


def find(doc, entry_id):
    for section in SECTIONS:
        for entry in doc['sections'][section]:
            if entry['id'] == entry_id:
                return section, entry
    return None, None


def update(entry_id, text, source='user'):
    if secret_hit(text):
        raise ValueError('内容疑似含秘密凭据，拒绝写入')
    doc = load()
    section, entry = find(doc, entry_id)
    if entry is None:
        raise ValueError('未找到条目：' + entry_id)
    entry.setdefault('history', []).append(
        {'time': entry.get('time'), 'source': entry.get('source'), 'text': entry.get('text')})
    entry['text'] = text
    entry['source'] = source
    entry['time'] = now()
    save(doc)
    return entry


def search(query, project=None):
    doc = load()
    hits = []
    for section in SECTIONS:
        for entry in doc['sections'][section]:
            if project and entry.get('project') != project:
                continue
            if re.search(query, entry.get('text', ''), re.I):
                hits.append({**entry, 'section': section})
    return hits


def conflicts():
    """同一项目+分区下被不同来源修改过的条目（可能存在分歧）。"""
    doc = load()
    out = []
    for section in SECTIONS:
        for entry in doc['sections'][section]:
            sources = {entry.get('source')}
            sources.update(h.get('source') for h in entry.get('history', []))
            sources.discard(None)
            if len(sources) > 1:
                out.append({'id': entry['id'], 'section': section,
                            'project': entry.get('project'), 'sources': sorted(sources),
                            'text': entry.get('text', '')[:120]})
    return out


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    add_p = sub.add_parser('add')
    add_p.add_argument('--section', required=True, choices=SECTIONS)
    add_p.add_argument('--text', required=True)
    add_p.add_argument('--project', default='default')
    add_p.add_argument('--source', default='user', choices=SOURCES)
    add_p.add_argument('--version', default='1')
    search_p = sub.add_parser('search')
    search_p.add_argument('--query', required=True)
    search_p.add_argument('--project')
    update_p = sub.add_parser('update')
    update_p.add_argument('--id', required=True)
    update_p.add_argument('--text', required=True)
    update_p.add_argument('--source', default='user', choices=SOURCES)
    sub.add_parser('conflicts')
    hist = sub.add_parser('history')
    hist.add_argument('--id', required=True)
    list_p = sub.add_parser('list')
    list_p.add_argument('--section', choices=SECTIONS)
    sub.add_parser('show')
    rm = sub.add_parser('remove')
    rm.add_argument('--id', required=True)
    a = parser.parse_args(argv)

    if a.action == 'add':
        entry = add(a.section, a.text, a.project, a.source, a.version)
        print(json.dumps({'id': entry['id'], 'project': entry['project'], 'section': a.section},
                         ensure_ascii=False))
        return 0
    if a.action == 'search':
        hits = search(a.query, a.project)
        print(json.dumps({'query': a.query, 'count': len(hits),
                          'hits': [{'id': h['id'], 'section': h['section'],
                                    'project': h.get('project'), 'source': h.get('source'),
                                    'text': h.get('text', '')[:120]} for h in hits]},
                         ensure_ascii=False, indent=2))
        return 0
    if a.action == 'update':
        entry = update(a.id, a.text, a.source)
        print(json.dumps({'id': entry['id'], 'history': len(entry['history'])},
                         ensure_ascii=False))
        return 0
    if a.action == 'conflicts':
        print(json.dumps(conflicts(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'history':
        doc = load()
        section, entry = find(doc, a.id)
        if entry is None:
            raise ValueError('未找到条目：' + a.id)
        print(json.dumps({'id': entry['id'], 'section': section, 'entry': entry},
                         ensure_ascii=False, indent=2))
        return 0
    doc = load()
    if a.action == 'remove':
        section, entry = find(doc, a.id)
        if entry is None:
            raise ValueError('未找到条目：' + a.id)
        doc['sections'][section].remove(entry)
        save(doc)
        print(json.dumps({'removed': a.id, 'section': section}, ensure_ascii=False))
        return 0
    if a.action == 'show':
        print(json.dumps(doc, ensure_ascii=False, indent=2))
        return 0
    if a.action == 'list':
        sections = [a.section] if a.section else list(SECTIONS)
        for section in sections:
            entries = doc['sections'].get(section, [])
            print('[' + section + '] ' + str(len(entries)) + ' 条')
            for entry in entries:
                print('  ' + entry['id'] + '  ' + entry.get('project', 'default') + ' / '
                      + entry.get('source', 'user') + '  ' + entry.get('text', '')[:90])
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
