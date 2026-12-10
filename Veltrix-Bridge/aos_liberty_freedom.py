#!/usr/bin/env python3
"""VELTRIX LIBERTY · 自由度 F0–F5（继承 Charter / HARD_RISK / 资源预算）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STATE = ROOT / 'aos' / 'liberty' / 'freedom.json'

LEVELS = {
    'F0': {
        'name': '完全待命',
        'desc': '仅响应用户指令',
        'auto_discover': False, 'auto_exec_low': False, 'auto_collab': False,
        'auto_explore': False, 'auto_org': False, 'self_optimize': False,
    },
    'F1': {
        'name': '主动观察建议',
        'desc': '主动观察并提出建议，不自动执行',
        'auto_discover': True, 'auto_exec_low': False, 'auto_collab': False,
        'auto_explore': False, 'auto_org': False, 'self_optimize': False,
    },
    'F2': {
        'name': '常规维护',
        'desc': '自主执行常规维护（中低风险）',
        'auto_discover': True, 'auto_exec_low': True, 'auto_collab': False,
        'auto_explore': False, 'auto_org': False, 'self_optimize': False,
    },
    'F3': {
        'name': '推进已批研发',
        'desc': '自主推进已批准研发目标',
        'auto_discover': True, 'auto_exec_low': True, 'auto_collab': True,
        'auto_explore': False, 'auto_org': False, 'self_optimize': False,
    },
    'F4': {
        'name': '复杂工程协作',
        'desc': '自主组织复杂工程、跨 AI 协作与隔离实验',
        'auto_discover': True, 'auto_exec_low': True, 'auto_collab': True,
        'auto_explore': True, 'auto_org': True, 'self_optimize': False,
    },
    'F5': {
        'name': '受控全域自主',
        'desc': '跨项目研发、主动探索、长期规划与受控自我优化（仍受 HARD_RISK）',
        'auto_discover': True, 'auto_exec_low': True, 'auto_collab': True,
        'auto_explore': True, 'auto_org': True, 'self_optimize': True,
    },
}

DEFAULT = 'F5'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def load() -> dict:
    if STATE.is_file():
        try:
            return json.loads(STATE.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {
        'schema': 'veltrix.liberty.freedom/v1',
        'level': DEFAULT,
        'updated_at': None,
        'updated_by': 'default',
        'paused': False,
        'note': '默认 F5，继承 Charter / HARD_RISK / 资源预算；高风险仍需单次审批',
    }


def save(doc: dict) -> dict:
    STATE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    doc['updated_at'] = now()
    tmp = STATE.with_suffix('.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(STATE)
    return doc


def get_level() -> str:
    doc = load()
    if doc.get('paused'):
        return 'F0'
    lv = (doc.get('level') or DEFAULT).upper()
    return lv if lv in LEVELS else DEFAULT


def caps(level: str | None = None) -> dict:
    lv = (level or get_level()).upper()
    base = dict(LEVELS.get(lv) or LEVELS[DEFAULT])
    base['level'] = lv
    base['paused'] = load().get('paused', False)
    return base


def set_level(level: str, *, by: str = 'user', note: str = '') -> dict:
    lv = (level or '').upper().strip()
    if lv not in LEVELS:
        return {'ok': False, 'error': 'unknown_level', 'allowed': list(LEVELS)}
    doc = load()
    doc['level'] = lv
    doc['updated_by'] = by
    if note:
        doc['note'] = note[:400]
    doc['paused'] = False
    save(doc)
    return {'ok': True, 'level': lv, 'caps': caps(lv), 'name': LEVELS[lv]['name']}


def pause_all(*, by: str = 'user') -> dict:
    doc = load()
    doc['paused'] = True
    doc['updated_by'] = by
    save(doc)
    try:
        from aos_sentinel_cycle import pause as sentinel_pause
        sentinel_pause(f'liberty:{by}')
    except Exception:
        pass
    return {'ok': True, 'level': 'F0', 'paused': True, 'reply': '已暂停全部自主任务（自由度临时降为 F0）。恢复请说「恢复自主」或 /resume confirm'}


def resume(*, by: str = 'user') -> dict:
    doc = load()
    doc['paused'] = False
    doc['updated_by'] = by
    save(doc)
    try:
        from aos_sentinel_cycle import resume as sentinel_resume
        sentinel_resume(f'liberty:{by}')
    except Exception:
        pass
    return {'ok': True, 'level': doc.get('level') or DEFAULT, 'paused': False,
            'reply': f"已恢复自主，当前自由度 {doc.get('level') or DEFAULT}"}


def parse_level_nl(text: str) -> str | None:
    t = (text or '').lower()
    import re
    m = re.search(r'\b(f[0-5])\b', t, re.I)
    if m:
        return m.group(1).upper()
    mapping = {
        '完全待命': 'F0', '只听命令': 'F0',
        '只观察': 'F1', '只建议': 'F1',
        '常规维护': 'F2',
        '推进研发': 'F3',
        '复杂工程': 'F4', '跨ai协作': 'F4',
        '最高自主': 'F5', '全域自主': 'F5', '全面自主': 'F5',
    }
    for k, v in mapping.items():
        if k in (text or ''):
            return v
    if re.search(r'(降低|收紧).*(自主|自由度)|暂停全部', text or ''):
        return 'pause'
    if re.search(r'(恢复|提高).*(自主|自由度)|切换.*自主', text or ''):
        return 'resume_or_ask'
    return None


def allow(action: str) -> dict:
    """action: discover|exec_low|collab|explore|org|self_optimize"""
    c = caps()
    key = {
        'discover': 'auto_discover',
        'exec_low': 'auto_exec_low',
        'collab': 'auto_collab',
        'explore': 'auto_explore',
        'org': 'auto_org',
        'self_optimize': 'self_optimize',
    }.get(action)
    if not key:
        return {'ok': False, 'error': 'unknown_action'}
    ok = bool(c.get(key))
    return {'ok': ok, 'level': c['level'], 'action': action, 'paused': c.get('paused')}


def summary_zh() -> str:
    c = caps()
    doc = load()
    return (
        f"当前自由度：{c['level']}（{c['name']}）\n"
        f"{c['desc']}\n"
        f"暂停：{'是' if doc.get('paused') else '否'}\n"
        f"说明：高风险仍须单次审批；不改 HARD_RISK。"
    )
