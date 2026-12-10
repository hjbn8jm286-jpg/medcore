#!/usr/bin/env python3
"""VELTRIX AOS · 故障指纹与熔断（解决无限恢复循环）。

同一 fingerprint 连续失败 ≥ max_failures（默认 3）→ open，拒绝重复同类自动恢复。
成功恢复 → closed。半开：冷却后允许一次试探。
禁止伪造恢复成功。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STORE = ROOT / 'aos' / 'recovery' / 'circuits.json'

DEFAULT_MAX = 3
DEFAULT_COOLDOWN_S = 1800  # 30 min


def now():
    return datetime.now(timezone.utc).isoformat()


def fingerprint(kind: str, node: str = '', detail: str = '') -> str:
    raw = '|'.join([kind.strip().lower(), (node or '').strip().lower(),
                    (detail or '').strip().lower()[:200]])
    return hashlib.sha256(raw.encode()).hexdigest()[:16]


def _load():
    if STORE.is_file():
        try:
            return json.loads(STORE.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'circuits': {}, 'events': []}


def _save(doc):
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = STORE.with_name(STORE.name + '.' + uuid.uuid4().hex + '.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    tmp.replace(STORE)


def _event(doc, entry):
    entry = dict(entry)
    entry.setdefault('at', now())
    entry.setdefault('id', uuid.uuid4().hex[:12])
    doc['events'] = (doc.get('events') or [])[-500:] + [entry]


def record_failure(kind: str, node: str = '', detail: str = '',
                   max_failures: int = DEFAULT_MAX,
                   cooldown_s: int = DEFAULT_COOLDOWN_S) -> dict:
    fp = fingerprint(kind, node, detail)
    doc = _load()
    c = doc['circuits'].get(fp) or {
        'fingerprint': fp, 'kind': kind, 'node': node, 'detail': detail[:200],
        'failures': 0, 'successes': 0, 'state': 'closed', 'opened_at': None,
        'last_failure_at': None, 'last_success_at': None,
        'max_failures': max_failures, 'cooldown_s': cooldown_s,
    }
    c['failures'] = int(c.get('failures') or 0) + 1
    c['last_failure_at'] = now()
    c['detail'] = detail[:200]
    if c['failures'] >= int(c.get('max_failures') or max_failures):
        c['state'] = 'open'
        c['opened_at'] = c.get('opened_at') or now()
    doc['circuits'][fp] = c
    _event(doc, {'type': 'failure', 'fingerprint': fp, 'failures': c['failures'],
                 'state': c['state'], 'kind': kind, 'node': node})
    _save(doc)
    return dict(c)


def record_success(kind: str, node: str = '', detail: str = '') -> dict:
    fp = fingerprint(kind, node, detail)
    doc = _load()
    c = doc['circuits'].get(fp) or {
        'fingerprint': fp, 'kind': kind, 'node': node, 'detail': detail[:200],
        'failures': 0, 'successes': 0, 'state': 'closed',
        'max_failures': DEFAULT_MAX, 'cooldown_s': DEFAULT_COOLDOWN_S,
    }
    c['successes'] = int(c.get('successes') or 0) + 1
    c['failures'] = 0
    c['state'] = 'closed'
    c['opened_at'] = None
    c['last_success_at'] = now()
    doc['circuits'][fp] = c
    _event(doc, {'type': 'success', 'fingerprint': fp, 'state': 'closed',
                 'kind': kind, 'node': node})
    _save(doc)
    return dict(c)


def allow_recovery(kind: str, node: str = '', detail: str = '') -> dict:
    """是否允许再次自动恢复。open 且未过冷却 → 拒绝；冷却到期 → half-open 允许一次。"""
    fp = fingerprint(kind, node, detail)
    doc = _load()
    c = doc['circuits'].get(fp)
    if not c:
        return {'allow': True, 'state': 'closed', 'fingerprint': fp, 'reason': '无历史故障'}
    state = c.get('state') or 'closed'
    if state == 'closed':
        return {'allow': True, 'state': 'closed', 'fingerprint': fp, 'circuit': c}
    # open → check cooldown
    opened = c.get('opened_at')
    cooldown = int(c.get('cooldown_s') or DEFAULT_COOLDOWN_S)
    age = None
    if opened:
        try:
            # approximate: parse ISO; fallback allow half-open by epoch file mtime
            from datetime import datetime
            opened_dt = datetime.fromisoformat(opened.replace('Z', '+00:00'))
            age = (datetime.now(timezone.utc) - opened_dt).total_seconds()
        except ValueError:
            age = None
    if age is not None and age >= cooldown:
        c['state'] = 'half_open'
        doc['circuits'][fp] = c
        _event(doc, {'type': 'half_open', 'fingerprint': fp})
        _save(doc)
        return {'allow': True, 'state': 'half_open', 'fingerprint': fp,
                'reason': '冷却结束，允许一次试探', 'circuit': c}
    return {
        'allow': False,
        'state': 'open',
        'fingerprint': fp,
        'reason': '同类故障已连续失败达上限，停止重复恢复；需改根因或换智能体',
        'circuit': c,
        'failures': c.get('failures'),
    }


def status() -> dict:
    doc = _load()
    circuits = list(doc.get('circuits', {}).values())
    open_n = sum(1 for c in circuits if c.get('state') == 'open')
    return {
        'at': now(),
        'open_count': open_n,
        'total': len(circuits),
        'circuits': circuits,
        'recent_events': (doc.get('events') or [])[-20:],
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description='AOS 故障熔断')
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('status')
    f = sub.add_parser('fail')
    f.add_argument('--kind', required=True)
    f.add_argument('--node', default='')
    f.add_argument('--detail', default='')
    s = sub.add_parser('success')
    s.add_argument('--kind', required=True)
    s.add_argument('--node', default='')
    s.add_argument('--detail', default='')
    a = sub.add_parser('allow')
    a.add_argument('--kind', required=True)
    a.add_argument('--node', default='')
    a.add_argument('--detail', default='')
    args = parser.parse_args(argv)
    if args.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
    elif args.action == 'fail':
        print(json.dumps(record_failure(args.kind, args.node, args.detail),
                         ensure_ascii=False, indent=2))
    elif args.action == 'success':
        print(json.dumps(record_success(args.kind, args.node, args.detail),
                         ensure_ascii=False, indent=2))
    elif args.action == 'allow':
        print(json.dumps(allow_recovery(args.kind, args.node, args.detail),
                         ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
