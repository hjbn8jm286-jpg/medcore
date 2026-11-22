#!/usr/bin/env python3
"""VELTRIX Project Memory Store —— 项目长期记忆库。

保存七类信息：goal / decisions / versions / progress / failures / evidence / todos。
写入前扫描凭据，拒绝密码、私钥、API Key 等秘密凭据进入普通记忆。

CLI：
  memory.py add --section decisions --text "采用 UTM 而非 Parallels 承载 Linux 节点"
  memory.py add --section goal --text "..."
  memory.py list [--section decisions]
  memory.py show
  memory.py remove --id <entry-id>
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
            return json.loads(STORE.read_text(encoding='utf-8'))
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


def add(section, text):
    if section not in SECTIONS:
        raise ValueError('未知分区：' + section + '；可选：' + ', '.join(SECTIONS))
    if secret_hit(text):
        raise ValueError('内容疑似含秘密凭据，拒绝写入记忆库；请脱敏后再存')
    doc = load()
    entry = {'id': uuid.uuid4().hex[:12], 'time': now(), 'text': text}
    doc['sections'][section].append(entry)
    save(doc)
    return entry


def remove(entry_id):
    doc = load()
    for section in SECTIONS:
        entries = doc['sections'][section]
        for index, entry in enumerate(entries):
            if entry['id'] == entry_id:
                del entries[index]
                save(doc)
                return {'removed': entry_id, 'section': section}
    raise ValueError('未找到条目：' + entry_id)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    add_p = sub.add_parser('add')
    add_p.add_argument('--section', required=True, choices=SECTIONS)
    add_p.add_argument('--text', required=True)
    list_p = sub.add_parser('list')
    list_p.add_argument('--section', choices=SECTIONS)
    sub.add_parser('show')
    rm = sub.add_parser('remove')
    rm.add_argument('--id', required=True)
    a = parser.parse_args(argv)

    if a.action == 'add':
        entry = add(a.section, a.text)
        print(json.dumps({'added': entry, 'section': a.section}, ensure_ascii=False, indent=2))
        return 0
    if a.action == 'remove':
        print(json.dumps(remove(a.id), ensure_ascii=False))
        return 0
    doc = load()
    if a.action == 'show':
        print(json.dumps(doc, ensure_ascii=False, indent=2))
        return 0
    if a.action == 'list':
        sections = [a.section] if a.section else list(SECTIONS)
        for section in sections:
            entries = doc['sections'].get(section, [])
            print('[' + section + '] ' + str(len(entries)) + ' 条')
            for entry in entries:
                print('  ' + entry['id'] + '  ' + entry['text'][:120])
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
