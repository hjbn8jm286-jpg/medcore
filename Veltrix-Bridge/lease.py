#!/usr/bin/env python3
"""VELTRIX Lease —— 任务租约：有活干时禁止自动关机。

  lease.py acquire --node windows --owner medcore --minutes 30 --purpose build
  lease.py renew   --node windows --minutes 30
  lease.py release --node windows
  lease.py check   --node windows
  lease.py list

语义：租约未过期 => 该节点受保护，standby 不得自动释放；
      租约过期且无心跳 => 视为异常，允许恢复（释放或告警）。
"""
import argparse
import json
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

STORE = Path.home() / 'Veltrix-Workspace' / 'leases'
HISTORY = STORE / 'history.jsonl'
DEFAULT_MINUTES = 30
MAX_MINUTES = 240          # 单次续期上限，防止无限占用
STALE_SECONDS = 300        # 心跳超过 5 分钟未续 => 视为失联


def now_ts():
    return int(time.time())


def now_iso(ts=None):
    return datetime.fromtimestamp(ts or now_ts(), timezone.utc).isoformat()


def _path(node):
    return STORE / (node + '.json')


def _log(entry):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    with HISTORY.open('a', encoding='utf-8') as handle:
        handle.write(json.dumps(entry, ensure_ascii=False) + '\n')


def get(node):
    path = _path(node)
    if not path.is_file():
        return None
    try:
        return json.loads(path.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return None


def _write(node, data):
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    _path(node).write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding='utf-8')


def acquire(node, owner='user', minutes=DEFAULT_MINUTES, purpose=''):
    minutes = max(1, min(int(minutes), MAX_MINUTES))
    ts = now_ts()
    data = {'node': node, 'owner': owner, 'purpose': purpose[:200],
            'started_at': now_iso(ts), 'started_ts': ts,
            'expires_at': now_iso(ts + minutes * 60), 'expires_ts': ts + minutes * 60,
            'heartbeat_ts': ts, 'minutes': minutes}
    _write(node, data)
    _log({'action': 'acquire', 'node': node, 'owner': owner, 'minutes': minutes, 'at': now_iso(ts)})
    return data


def renew(node, minutes=DEFAULT_MINUTES):
    data = get(node)
    if not data:
        return acquire(node, 'unknown', minutes, 'auto-created on renew')
    minutes = max(1, min(int(minutes), MAX_MINUTES))
    ts = now_ts()
    data.update({'expires_ts': ts + minutes * 60, 'expires_at': now_iso(ts + minutes * 60),
                 'heartbeat_ts': ts, 'minutes': minutes})
    _write(node, data)
    _log({'action': 'renew', 'node': node, 'minutes': minutes, 'at': now_iso(ts)})
    return data


def release(node, reason=''):
    data = get(node)
    if not data:
        return {'node': node, 'released': False, 'note': '无租约'}
    path = _path(node)
    try:
        path.unlink()
    except OSError:
        pass
    _log({'action': 'release', 'node': node, 'owner': data.get('owner'),
          'reason': reason[:200], 'at': now_iso()})
    return {'node': node, 'released': True, 'owner': data.get('owner')}


def check(node):
    data = get(node)
    if not data:
        return {'node': node, 'leased': False, 'protected': False,
                'note': '无租约，可被空闲释放'}
    ts = now_ts()
    expires = data.get('expires_ts', 0)
    heartbeat = data.get('heartbeat_ts', 0)
    expired = ts > expires
    stale = (ts - heartbeat) > STALE_SECONDS and not expired
    return {'node': node, 'leased': True, 'owner': data.get('owner'),
            'purpose': data.get('purpose'), 'expires_at': data.get('expires_at'),
            'remaining_seconds': max(0, expires - ts),
            'expired': expired, 'stale': stale,
            'protected': (not expired),
            'note': ('租约有效，禁止自动关机' if not expired else '租约已过期'),
            'stale_note': ('心跳超过 5 分钟未更新，任务可能已异常' if stale else '')}


def list_all():
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for path in sorted(STORE.glob('*.json')):
        data = get(path.stem)
        if data:
            rows.append(check(path.stem))
    return {'leases': rows, 'count': len(rows)}


def history(limit=20):
    if not HISTORY.is_file():
        return {'count': 0, 'rows': []}
    rows = [json.loads(line) for line in HISTORY.read_text(encoding='utf-8').splitlines() if line.strip()]
    return {'count': len(rows), 'rows': rows[-limit:]}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    a1 = sub.add_parser('acquire')
    a1.add_argument('--node', required=True)
    a1.add_argument('--owner', default='user')
    a1.add_argument('--minutes', type=int, default=DEFAULT_MINUTES)
    a1.add_argument('--purpose', default='')
    r1 = sub.add_parser('renew')
    r1.add_argument('--node', required=True)
    r1.add_argument('--minutes', type=int, default=DEFAULT_MINUTES)
    s1 = sub.add_parser('release')
    s1.add_argument('--node', required=True)
    s1.add_argument('--reason', default='')
    c1 = sub.add_parser('check')
    c1.add_argument('--node', required=True)
    sub.add_parser('list')
    h1 = sub.add_parser('history')
    h1.add_argument('--limit', type=int, default=20)
    a = parser.parse_args(argv)
    if a.action == 'acquire':
        print(json.dumps(acquire(a.node, a.owner, a.minutes, a.purpose), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'renew':
        print(json.dumps(renew(a.node, a.minutes), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'release':
        print(json.dumps(release(a.node, a.reason), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'check':
        print(json.dumps(check(a.node), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'list':
        print(json.dumps(list_all(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'history':
        print(json.dumps(history(a.limit), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
