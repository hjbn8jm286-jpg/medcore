#!/usr/bin/env python3
"""夜莺 N2 · Nexus Agent Bus — Codex/Cursor/DeepSeek 持久化消息总线。

复用现有 AI id；禁止无限制闲聊；服务于真实任务。
"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
BUS = ROOT / 'aos' / 'nexus' / 'bus'
INBOX = BUS / 'inbox'
ARCHIVE = BUS / 'archive'
DEDUP = BUS / 'dedup.json'

AGENTS = ('deepseek', 'cursor', 'codex', 'claude', 'system', 'user')
MSG_TYPES = (
    'task', 'assist', 'progress', 'code.changed', 'review', 'test',
    'handoff.request', 'handoff.accept', 'issue', 'decision', 'query', 'ack',
)


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def _load_dedup() -> dict:
    if DEDUP.is_file():
        try:
            return json.loads(DEDUP.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'ids': {}, 'updated_at': None}


def send(sender: str, receiver: str, msg_type: str, content: str, *,
         project_id: str | None = None, task_id: str | None = None,
         files: list | None = None, priority: str = 'normal',
         dedupe_key: str | None = None) -> dict:
    sender = (sender or '').lower()
    receiver = (receiver or '').lower()
    if sender not in AGENTS or receiver not in AGENTS:
        return {'ok': False, 'error': 'unknown_agent'}
    if msg_type not in MSG_TYPES:
        return {'ok': False, 'error': 'unknown_msg_type', 'allowed': list(MSG_TYPES)}
    content = (content or '').strip()
    if len(content) < 2:
        return {'ok': False, 'error': 'empty_content'}
    # 禁止密钥进入总线
    if any(k in content.lower() for k in ('api_key', 'bearer ', 'password', 'secret=', '凭证')):
        return {'ok': False, 'error': 'secrets_forbidden_on_bus'}

    dedup = _load_dedup()
    if dedupe_key and dedupe_key in dedup.get('ids', {}):
        return {'ok': True, 'deduped': True, 'id': dedup['ids'][dedupe_key]}

    mid = uuid.uuid4().hex
    msg = {
        'schema': 'veltrix.nexus.bus.msg/v1',
        'id': mid,
        'sender': sender,
        'receiver': receiver,
        'project_id': project_id,
        'task_id': task_id,
        'type': msg_type,
        'content': content[:4000],
        'files': files or [],
        'at': now(),
        'priority': priority,
        'ack': False,
        'acked_at': None,
        'retries': 0,
        'status': 'queued',
    }
    path = INBOX / receiver / f'{mid}.json'
    _write(path, msg)
    if dedupe_key:
        dedup.setdefault('ids', {})[dedupe_key] = mid
        # trim
        if len(dedup['ids']) > 2000:
            keys = list(dedup['ids'].keys())[-1000:]
            dedup['ids'] = {k: dedup['ids'][k] for k in keys}
        dedup['updated_at'] = now()
        _write(DEDUP, dedup)
    return {'ok': True, 'message': msg, 'path': str(path)}


def receive(agent: str, *, limit: int = 20, ack: bool = False) -> dict:
    agent = (agent or '').lower()
    folder = INBOX / agent
    if not folder.is_dir():
        return {'ok': True, 'messages': []}
    rows = []
    # 最新优先，避免积压旧消息淹没新挑战/任务
    for p in sorted(folder.glob('*.json'), key=lambda x: x.stat().st_mtime, reverse=True)[:limit]:
        try:
            msg = json.loads(p.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            continue
        if msg.get('status') == 'acked' and not ack:
            continue
        rows.append(msg)
        if ack:
            msg['ack'] = True
            msg['acked_at'] = now()
            msg['status'] = 'acked'
            _write(p, msg)
            arch = ARCHIVE / agent / p.name
            _write(arch, msg)
            try:
                p.unlink()
            except OSError:
                pass
    return {'ok': True, 'agent': agent, 'messages': rows, 'n': len(rows)}


def ack(agent: str, message_id: str) -> dict:
    p = INBOX / agent.lower() / f'{message_id}.json'
    if not p.is_file():
        return {'ok': False, 'error': 'not_found'}
    msg = json.loads(p.read_text(encoding='utf-8'))
    msg['ack'] = True
    msg['acked_at'] = now()
    msg['status'] = 'acked'
    _write(ARCHIVE / agent.lower() / p.name, msg)
    p.unlink(missing_ok=True)
    return {'ok': True, 'id': message_id}


def offline_pending(agent: str) -> dict:
    folder = INBOX / agent.lower()
    n = len(list(folder.glob('*.json'))) if folder.is_dir() else 0
    return {'ok': True, 'agent': agent, 'pending': n}
