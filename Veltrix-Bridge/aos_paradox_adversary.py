#!/usr/bin/env python3
"""PARADOX P3 · 创造者/挑战者/验证者对抗（角色可互换；异议可并存）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
DEBATES = ROOT / 'aos' / 'paradox' / 'debates'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


ROLES = ('creator', 'challenger', 'verifier')
AGENTS = ('cursor', 'codex', 'deepseek')


def start_debate(*, topic: str, assignment: dict | None = None) -> dict:
    """assignment: {creator, challenger, verifier} → agent ids；默认可轮换。"""
    assignment = assignment or {
        'creator': 'cursor', 'challenger': 'codex', 'verifier': 'deepseek',
    }
    for r in ROLES:
        if assignment.get(r) not in AGENTS:
            return {'ok': False, 'error': 'bad_assignment', 'allowed': AGENTS}
    did = 'D-' + datetime.now(timezone.utc).strftime('%H%M%S') + Path(topic[:8]).name.replace('/', '')[:6]
    import uuid
    did = 'D-' + uuid.uuid4().hex[:10]
    doc = {
        'schema': 'veltrix.paradox.debate/v1',
        'id': did,
        'topic': topic[:500],
        'roles': assignment,
        'positions': {},
        'disagreements': [],
        'evidence': [],
        'consensus_forced': False,
        'status': 'open',
        'at': now(),
    }
    # 总线真实消息（非模拟）
    try:
        from aos_nexus_bus import send
        mapping = {
            'creator': f'【创造者】请提出并实现方案要点：{topic[:300]}',
            'challenger': f'【挑战者】请寻找缺陷、反例与替代路线：{topic[:300]}（禁止为一致而掩盖问题）',
            'verifier': f'【验证者】请独立测试与证据审查：{topic[:300]}',
        }
        sent = []
        for role, agent in assignment.items():
            # 从 system 视角发往各角色
            others = [a for a in AGENTS if a != agent]
            to = agent
            frm = others[0] if others else 'cursor'
            r = send(frm, to, 'assist', mapping[role],
                     project_id='veltrix-aos', priority='high',
                     dedupe_key=f'paradox-debate:{did}:{role}')
            sent.append({'role': role, 'to': to, 'ok': bool(r.get('ok', True)), 'id': r.get('id')})
        doc['bus'] = sent
    except Exception as e:
        doc['bus_error'] = str(e)[:160]
    DEBATES.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = DEBATES / f'{did}.json'
    path.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    path.chmod(0o600)
    return {'ok': True, 'debate': doc}


def rotate_roles(debate_id: str) -> dict:
    p = DEBATES / f'{debate_id}.json'
    if not p.is_file():
        return {'ok': False, 'error': 'not_found'}
    doc = json.loads(p.read_text(encoding='utf-8'))
    roles = doc.get('roles') or {}
    # 循环：creator→challenger→verifier→creator
    order = [roles.get('creator'), roles.get('challenger'), roles.get('verifier')]
    if len(set(order)) < 3:
        return {'ok': False, 'error': 'cannot_rotate'}
    doc['roles'] = {
        'creator': order[1], 'challenger': order[2], 'verifier': order[0],
    }
    doc['rotated_at'] = now()
    p.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return {'ok': True, 'roles': doc['roles'], 'debate_id': debate_id}


def record_disagreement(debate_id: str, *, agent: str, claim: str) -> dict:
    p = DEBATES / f'{debate_id}.json'
    if not p.is_file():
        return {'ok': False, 'error': 'not_found'}
    doc = json.loads(p.read_text(encoding='utf-8'))
    doc.setdefault('disagreements', []).append({
        'at': now(), 'agent': agent, 'claim': claim[:800],
    })
    # 明确禁止强制一致
    doc['consensus_forced'] = False
    p.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return {'ok': True, 'n': len(doc['disagreements'])}
