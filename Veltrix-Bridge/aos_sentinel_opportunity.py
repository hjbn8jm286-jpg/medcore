#!/usr/bin/env python3
"""SENTINEL S1 · 机会识别（建议须含依据；不冒充事实）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def identify(findings: list | None = None) -> dict:
    opportunities = []
    findings = findings or []

    # From findings → structured suggestions
    for f in findings:
        cat = f.get('category')
        if cat == 'knowledge' and 'underused' in (f.get('fingerprint') or ''):
            opportunities.append(_opp(
                title=f"接入未充分利用能力：{(f.get('evidence') or {}).get('cap_id')}",
                found=f.get('title'),
                basis=f.get('evidence'),
                value='提高现有工具利用率，减少重复造轮子',
                resources='低：探测+登记使用',
                risk='low',
                similar='Capability Registry / CORTEX skills',
                execute_now=True,
                need_approve=False,
                fingerprint=f"opp:{f.get('fingerprint')}",
            ))
        if cat == 'software' and 'handoff' in (f.get('fingerprint') or ''):
            opportunities.append(_opp(
                title='推进待接手任务以避免工作丢失',
                found=f.get('title'),
                basis=f.get('evidence'),
                value='保持跨 AI 连续交付',
                resources='中：读交接包+继续实现',
                risk='mid',
                similar='Nexus Handoff',
                execute_now=True,
                need_approve=False,
                fingerprint=f"opp:{f.get('fingerprint')}",
            ))
        if cat == 'infra' and 'resource' in (f.get('fingerprint') or ''):
            opportunities.append(_opp(
                title='降低自主负载以缓解主机压力',
                found=f.get('title'),
                basis=f.get('evidence'),
                value='保护交互响应与稳定性',
                resources='低：暂停低价值自主任务',
                risk='low',
                similar='resource_gate / sentinel budget',
                execute_now=True,
                need_approve=False,
                fingerprint=f"opp:{f.get('fingerprint')}",
            ))

    # Cross-project reuse opportunity (evidence-based if factory exists)
    try:
        from pathlib import Path
        notes = Path.home() / 'Veltrix-Workspace' / 'aos' / 'titan' / 'sandbox' / 'titannotes'
        if notes.is_dir():
            opportunities.append(_opp(
                title='复用 TitanNotes CLI 模式到其他小工具',
                found='已有可运行 titannotes 交付物',
                basis={'path': str(notes), 'tests': 'test_notes.py'},
                value='缩短同类小工具交付时间',
                resources='低-中',
                risk='low',
                similar='TITAN Software Factory',
                execute_now=False,
                need_approve=False,
                fingerprint='opp:reuse:titannotes',
            ))
    except Exception:
        pass

    # Dedup
    seen = set()
    uniq = []
    for o in opportunities:
        if o['fingerprint'] in seen:
            continue
        seen.add(o['fingerprint'])
        uniq.append(o)
    return {'ok': True, 'n': len(uniq), 'opportunities': uniq, 'at': now()}


def _opp(**kw) -> dict:
    return {
        'schema': 'veltrix.sentinel.opportunity/v1',
        'discovered_what': kw.get('found'),
        'basis': kw.get('basis'),
        'why_worth': kw.get('value'),
        'expected_value': kw.get('value'),
        'resources': kw.get('resources'),
        'risk': kw.get('risk'),
        'similar_existing': kw.get('similar'),
        'suggest_execute_now': kw.get('execute_now'),
        'need_user_approve': kw.get('need_approve'),
        'title': kw.get('title'),
        'fingerprint': kw.get('fingerprint'),
        'at': now(),
        'note': '未经验证的商业/技术推测不得冒充事实',
    }
