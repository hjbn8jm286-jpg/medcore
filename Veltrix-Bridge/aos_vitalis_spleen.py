#!/usr/bin/env python3
"""VITALIS V5 · 脾：信息运化 → 技能生成（复用 cortex skills/forge + 防重复）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def metabolize(raw: str, *, project_id: str = 'veltrix-aos') -> dict:
    """清洗→分类→验证门禁→可提炼为技能草案（不自动启用）。"""
    text = (raw or '').strip()
    if not text:
        return {'ok': False, 'error': 'empty'}
    gate = {}
    try:
        from aos_nexus_features import anti_duplication_gate
        gate = anti_duplication_gate(project_id, text)
    except Exception as e:
        gate = {'error': str(e)[:120]}
    draft = {
        'cleaned': text[:2000],
        'category': 'engineering_skill' if any(k in text for k in ('修复', '测试', '部署', 'fix', 'test')) else 'knowledge',
        'dupe_gate': gate,
        'verified': False,
        'promoted': False,
        'at': now(),
    }
    if gate.get('decision') in ('block', 'duplicate', 'exists'):
        return {'ok': False, 'error': 'duplicate_blocked', 'draft': draft, 'gate': gate}
    return {'ok': True, 'draft': draft}


def mint_and_test(*, name: str, when: str, how: str, steps: list | None = None,
                  deps: list | None = None) -> dict:
    """生成技能并独立验证；未通过不得正式启用。"""
    try:
        from aos_cortex_skills import mint_skill, test_and_promote
        m = mint_skill(name=name, when=when, how=how, steps=steps or [], deps=deps or [])
        sid = (m.get('skill') or m).get('id') if isinstance(m, dict) else None
        if not sid and isinstance(m, dict):
            sid = m.get('id')
        if not sid:
            return {'ok': False, 'error': 'mint_failed', 'mint': m}
        t = test_and_promote(sid)
        return {'ok': bool(t.get('ok') or t.get('promoted') or t.get('status') == 'active'),
                'mint': m, 'test': t, 'skill_id': sid, 'at': now()}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200]}


def reuse(query: str) -> dict:
    try:
        from aos_cortex_skills import find_skill
        return {'ok': True, 'result': find_skill(query), 'at': now()}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:160]}


def summary_zh() -> str:
    try:
        from aos_cortex_skills import find_skill
        r = find_skill('vitalis')
        n = len((r.get('skills') or r.get('matches') or [])) if isinstance(r, dict) else 0
    except Exception:
        n = '未知'
    return f'【脾】知识运化与技能\n· 检索命中样本：{n}\n· 新技能须独立验证后才启用'
