#!/usr/bin/env python3
"""VELTRIX LIBERTY · 持久化多轮对话上下文（与真实任务状态同步）。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
CTX = ROOT / 'aos' / 'liberty' / 'dialog'
MAX_TURNS = 40


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _path(chat_id: str | int) -> Path:
    CTX.mkdir(parents=True, exist_ok=True, mode=0o700)
    return CTX / f'chat-{chat_id}.json'


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(path)


def load(chat_id: str | int) -> dict:
    p = _path(chat_id)
    if not p.is_file():
        return {
            'schema': 'veltrix.liberty.dialog/v1',
            'chat_id': str(chat_id),
            'turns': [],
            'focus': {},
            'report_depth': 'normal',
            'updated_at': None,
        }
    try:
        return json.loads(p.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return {'schema': 'veltrix.liberty.dialog/v1', 'chat_id': str(chat_id),
                'turns': [], 'focus': {}, 'report_depth': 'normal'}


def save(doc: dict) -> dict:
    chat_id = doc.get('chat_id') or 'unknown'
    doc['updated_at'] = now()
    turns = doc.get('turns') or []
    if len(turns) > MAX_TURNS:
        doc['turns'] = turns[-MAX_TURNS:]
    _write(_path(chat_id), doc)
    return doc


def append_turn(chat_id: str | int, *, role: str, text: str,
                intent: str | None = None, meta: dict | None = None) -> dict:
    doc = load(chat_id)
    doc.setdefault('turns', []).append({
        'id': uuid.uuid4().hex[:10],
        'at': now(),
        'role': role,
        'text': (text or '')[:2000],
        'intent': intent,
        'meta': meta or {},
    })
    return save(doc)


def set_focus(chat_id: str | int, **kwargs) -> dict:
    doc = load(chat_id)
    focus = dict(doc.get('focus') or {})
    for k, v in kwargs.items():
        if v is None:
            focus.pop(k, None)
        else:
            focus[k] = v
    doc['focus'] = focus
    return save(doc)


def set_report_depth(chat_id: str | int, depth: str) -> dict:
    if depth not in ('minimal', 'normal', 'deep', 'strategy'):
        depth = 'normal'
    doc = load(chat_id)
    doc['report_depth'] = depth
    return save(doc)


def context_blob(chat_id: str | int, *, last_n: int = 8) -> str:
    """供语义模型使用的短上下文（不含密钥）。"""
    doc = load(chat_id)
    lines = []
    focus = doc.get('focus') or {}
    if focus:
        lines.append('当前焦点：' + json.dumps(focus, ensure_ascii=False)[:400])
    depth = doc.get('report_depth') or 'normal'
    lines.append(f'报告深度：{depth}')
    for t in (doc.get('turns') or [])[-last_n:]:
        role = '用户' if t.get('role') == 'user' else '系统'
        lines.append(f"{role}：{(t.get('text') or '')[:300]}")
    return '\n'.join(lines)


def resolve_followup_refs(text: str, chat_id: str | int) -> str:
    """把「他们/刚才/继续」等指代展开成可执行文本（不虚构任务）。"""
    t = (text or '').strip()
    if not t:
        return t
    doc = load(chat_id)
    focus = doc.get('focus') or {}
    # 指代展开
    if any(x in t for x in ('他们', '继续干', '继续做', '接着', '刚才', '这个', '那个')):
        bits = []
        if focus.get('agents'):
            bits.append('涉及 AI：' + ','.join(focus['agents']))
        if focus.get('task_id'):
            bits.append('任务：' + str(focus['task_id']))
        if focus.get('project_id'):
            bits.append('项目：' + str(focus['project_id']))
        if focus.get('last_intent'):
            bits.append('上一意图：' + str(focus['last_intent']))
        if bits and not any(k in t for k in ('AP-', 'ST-', 'Codex', 'Cursor', 'DeepSeek', 'MedCore')):
            return t + '\n（上下文：' + '；'.join(bits) + '）'
    return t
