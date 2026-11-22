#!/usr/bin/env python3
"""VELTRIX Notion —— 把项目知识同步到 Notion（需用户授权的工作区页面）。

  notion.py status
  notion.py push --project factory/fib
安全：令牌只在凭据库（~/.dsh/.credentials.yaml），不打印；只追加块，不删除用户内容。
"""
import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import knowledge

CRED = Path.home() / '.dsh' / '.credentials.yaml'
PAGE_FILE = Path.home() / 'Veltrix-Workspace' / 'configs' / 'notion.json'
API = 'https://api.notion.com/v1'
VERSION = '2022-06-28'


def token():
    if not CRED.is_file():
        return None
    match = re.search(r'NOTION_TOKEN:\s*(\S+)', CRED.read_text(encoding='utf-8'))
    return match.group(1).strip() if match else None


def _config():
    if PAGE_FILE.is_file():
        try:
            return json.loads(PAGE_FILE.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {}


def _save_config(cfg):
    PAGE_FILE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    PAGE_FILE.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding='utf-8')


def _call(method, path, body=None):
    tok = token()
    if not tok:
        raise ValueError('未配置 NOTION_TOKEN')
    command = ['curl', '-s', '--max-time', '25', '-X', method, API + path,
               '-H', 'Authorization: Bearer ' + tok,
               '-H', 'Notion-Version: ' + VERSION,
               '-H', 'Content-Type: application/json']
    if body is not None:
        command += ['-d', json.dumps(body, ensure_ascii=False)]
    result = subprocess.run(command, capture_output=True, text=True, timeout=40)
    try:
        return json.loads(result.stdout or '{}')
    except ValueError:
        raise ValueError('Notion 返回非 JSON：' + (result.stdout or '')[:120])


def status():
    me = _call('GET', '/users/me')
    cfg = _config()
    info = {'bot': me.get('name'), 'type': me.get('type'), 'page_id': cfg.get('page_id'),
            'page_url': cfg.get('page_url')}
    if not cfg.get('page_id'):
        found = _call('POST', '/search', {'page_size': 5})
        info['candidate_pages'] = [
            {'id': r.get('id'), 'object': r.get('object')} for r in found.get('results', [])[:5]]
    return info


def set_page(page_id, url=''):
    cfg = _config()
    cfg['page_id'] = page_id
    cfg['page_url'] = url
    _save_config(cfg)
    return {'page_id': page_id, 'page_url': url}


def push(project, limit=20):
    cfg = _config()
    page_id = cfg.get('page_id')
    if not page_id:
        raise ValueError('未设置 Notion 页面：先 notion.py set-page --id <id>')
    doc = knowledge.load(project)
    entries = doc.get('entries', [])[-limit:]
    if not entries:
        return {'pushed': 0, 'note': '该知识库为空'}
    children = []
    for entry in entries:
        text = '[%s] %s' % (entry.get('kind'), entry.get('summary', ''))[:1800]
        children.append({'object': 'block', 'type': 'bulleted_list_item',
                         'bulleted_list_item': {'rich_text': [{'type': 'text', 'text': {'content': text}}]}})
    # Notion 单次最多 100 块
    result = _call('PATCH', '/blocks/%s/children' % page_id, {'children': children[:100]})
    ok = bool(result.get('results'))
    return {'pushed': len(children[:100]), 'ok': ok, 'first_block': (result.get('results') or [{}])[0].get('id', '')[:12]}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('status')
    sp = sub.add_parser('set-page')
    sp.add_argument('--id', required=True)
    sp.add_argument('--url', default='')
    pu = sub.add_parser('push')
    pu.add_argument('--project', required=True)
    pu.add_argument('--limit', type=int, default=20)
    a = parser.parse_args(argv)
    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'set-page':
        print(json.dumps(set_page(a.id, a.url), ensure_ascii=False))
        return 0
    if a.action == 'push':
        print(json.dumps(push(a.project, a.limit), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
