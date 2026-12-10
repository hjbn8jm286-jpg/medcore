#!/usr/bin/env python3
"""OMNIVERSE O4 · 统一移动通信网关（设备注册/会话/离线队列；不暴露未认证公网 SSH）。"""
from __future__ import annotations

import hashlib
import json
import secrets
import uuid
from datetime import datetime, timezone, timedelta
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
GW = ROOT / 'aos' / 'omniverse' / 'gateway'
DEVICES = GW / 'devices.json'
SESSIONS = GW / 'sessions.json'
QUEUE = GW / 'offline_queue.jsonl'
AUDIT = GW / 'audit.jsonl'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(path)


def _load(path: Path, default: dict) -> dict:
    if path.is_file():
        try:
            return json.loads(path.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return dict(default)


def _audit(event: str, detail: dict) -> None:
    GW.mkdir(parents=True, exist_ok=True, mode=0o700)
    with AUDIT.open('a', encoding='utf-8') as f:
        f.write(json.dumps({'at': now(), 'event': event, **detail}, ensure_ascii=False) + '\n')


def register_device(*, name: str, platform: str, public_key_hint: str = '') -> dict:
    """注册设备；返回 device_id + enroll_secret（一次性展示）。不扩大 AI 权限。"""
    platform = (platform or '').lower()
    if platform not in ('iphone', 'ipad', 'macos', 'telegram', 'other'):
        return {'ok': False, 'error': 'bad_platform', 'allowed': ['iphone', 'ipad', 'macos', 'telegram', 'other']}
    doc = _load(DEVICES, {'schema': 'veltrix.omniverse.devices/v1', 'devices': {}})
    did = 'DEV-' + uuid.uuid4().hex[:12]
    secret = secrets.token_urlsafe(24)
    secret_hash = hashlib.sha256(secret.encode()).hexdigest()
    doc['devices'][did] = {
        'id': did, 'name': name[:80], 'platform': platform,
        'secret_hash': secret_hash, 'public_key_hint': public_key_hint[:120],
        'status': 'active', 'created_at': now(), 'last_seen': None,
        'revoked': False,
    }
    _write(DEVICES, doc)
    _audit('device_register', {'device_id': did, 'platform': platform})
    return {
        'ok': True, 'device_id': did, 'enroll_secret': secret,
        'note': '请将 enroll_secret 存入设备 Keychain；服务端只存哈希',
        'bind': 'loopback_or_private_network_only',
    }


def touch_device(device_id: str, *, ua: str = '', ip: str = '') -> dict:
    doc = _load(DEVICES, {'devices': {}})
    d = (doc.get('devices') or {}).get(device_id)
    if not d or d.get('revoked'):
        return {'ok': False, 'error': 'device_invalid'}
    d['last_seen'] = now()
    if ua:
        d['last_ua'] = ua[:200]
    if ip:
        d['last_ip'] = ip[:80]
    _write(DEVICES, doc)
    return {'ok': True, 'at': d['last_seen'], 'device_id': d['id'], 'platform': d.get('platform')}


def list_devices() -> dict:
    doc = _load(DEVICES, {'devices': {}})
    items = list((doc.get('devices') or {}).values())
    return {'ok': True, 'devices': items, 'n': len(items)}


def revoke_device(device_id: str) -> dict:
    doc = _load(DEVICES, {'devices': {}})
    d = (doc.get('devices') or {}).get(device_id)
    if not d:
        return {'ok': False, 'error': 'not_found'}
    d['revoked'] = True
    d['status'] = 'revoked'
    d['revoked_at'] = now()
    # 失效会话
    sess = _load(SESSIONS, {'sessions': {}})
    for sid, s in list((sess.get('sessions') or {}).items()):
        if s.get('device_id') == device_id:
            s['status'] = 'revoked'
    _write(DEVICES, doc)
    _write(SESSIONS, sess)
    _audit('device_revoke', {'device_id': device_id})
    return {'ok': True, 'device_id': device_id, 'status': 'revoked'}


def open_session(device_id: str, enroll_secret: str) -> dict:
    doc = _load(DEVICES, {'devices': {}})
    d = (doc.get('devices') or {}).get(device_id)
    if not d or d.get('revoked'):
        return {'ok': False, 'error': 'device_invalid'}
    h = hashlib.sha256((enroll_secret or '').encode()).hexdigest()
    if not secrets.compare_digest(h, d.get('secret_hash') or ''):
        _audit('session_auth_fail', {'device_id': device_id})
        return {'ok': False, 'error': 'auth_failed'}
    sid = 'SES-' + uuid.uuid4().hex[:16]
    sess = _load(SESSIONS, {'schema': 'veltrix.omniverse.sessions/v1', 'sessions': {}})
    sess.setdefault('sessions', {})[sid] = {
        'id': sid, 'device_id': device_id, 'status': 'active',
        'opened_at': now(),
        'expires_at': (datetime.now(timezone.utc) + timedelta(hours=12)).isoformat(),
        'nonce_seen': [],
    }
    d['last_seen'] = now()
    _write(DEVICES, doc)
    _write(SESSIONS, sess)
    _audit('session_open', {'session_id': sid, 'device_id': device_id})
    return {'ok': True, 'session_id': sid, 'expires_at': sess['sessions'][sid]['expires_at']}


def host_presence() -> dict:
    """Mac 在线/休眠诚实状态。"""
    try:
        import resources
        p = resources.pressure(sample_pageouts=False)
        return {
            'ok': True, 'host': 'macos', 'online': True,
            'pressure': p.get('level'),
            'note': '本进程可响应即视为在线；无法探测时不得假装任务已执行',
        }
    except Exception as e:
        return {'ok': False, 'online': False, 'error': str(e)[:120],
                'note': '主机状态未知 — 移动端应显示离线/不可达，不得假装成功'}


def enqueue_offline(device_id: str, task: dict) -> dict:
    GW.mkdir(parents=True, exist_ok=True, mode=0o700)
    qid = 'Q-' + uuid.uuid4().hex[:10]
    entry = {
        'id': qid, 'at': now(), 'device_id': device_id,
        'task': task, 'status': 'queued',
    }
    with QUEUE.open('a', encoding='utf-8') as f:
        f.write(json.dumps(entry, ensure_ascii=False) + '\n')
    return {'ok': True, 'queued': True, 'queue_id': qid}


def _read_queue_rows() -> list[dict]:
    if not QUEUE.is_file():
        return []
    rows = []
    for line in QUEUE.read_text(encoding='utf-8').splitlines():
        if not line.strip():
            continue
        try:
            rows.append(json.loads(line))
        except Exception:
            continue
    return rows


def _write_queue_rows(rows: list[dict]) -> None:
    GW.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = QUEUE.with_suffix('.jsonl.tmp')
    with tmp.open('w', encoding='utf-8') as f:
        for r in rows[-500:]:
            f.write(json.dumps(r, ensure_ascii=False) + '\n')
    tmp.replace(QUEUE)


def pull_queue(device_id: str, *, limit: int = 10) -> dict:
    """设备拉取待投递任务；状态改为 delivered_to_device（≠用户已读）。"""
    device_id = (device_id or '').strip()
    if not device_id:
        return {'ok': False, 'error': 'device_id_required'}
    touch_device(device_id)
    rows = _read_queue_rows()
    pulled = []
    for r in rows:
        if r.get('device_id') != device_id:
            continue
        if r.get('status') != 'queued':
            continue
        r['status'] = 'delivered_to_device'
        r['delivered_at'] = now()
        pulled.append(r)
        if len(pulled) >= limit:
            break
    if pulled:
        _write_queue_rows(rows)
        _audit('queue_pull', {'device_id': device_id, 'n': len(pulled),
                              'ids': [p.get('id') for p in pulled]})
    return {
        'ok': True, 'device_id': device_id, 'n': len(pulled), 'items': pulled,
        'note': 'delivered_to_device≠user_read；App 展示后应 ack',
    }


def ack_queue(device_id: str, queue_ids: list[str] | None = None) -> dict:
    """设备确认已展示/消费。"""
    device_id = (device_id or '').strip()
    ids = set(queue_ids or [])
    rows = _read_queue_rows()
    n = 0
    for r in rows:
        if r.get('device_id') != device_id:
            continue
        if r.get('status') not in ('delivered_to_device', 'queued'):
            continue
        if ids and r.get('id') not in ids:
            continue
        r['status'] = 'acked'
        r['acked_at'] = now()
        n += 1
    if n:
        _write_queue_rows(rows)
        _audit('queue_ack', {'device_id': device_id, 'n': n})
    return {'ok': True, 'acked_n': n}


def status() -> dict:
    doc = _load(DEVICES, {'devices': {}})
    sess = _load(SESSIONS, {'sessions': {}})
    devices = doc.get('devices') or {}
    return {
        'ok': True,
        'devices_n': len(devices),
        'active_devices': sum(1 for d in devices.values() if not d.get('revoked')),
        'sessions_n': len(sess.get('sessions') or {}),
        'host': host_presence(),
        'public_ssh_exposed': False,
        'note': '仅私有网络/本机环回；未认证控制面不得上公网',
        'at': now(),
    }
