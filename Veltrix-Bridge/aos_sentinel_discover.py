#!/usr/bin/env python3
"""SENTINEL S1 · 主动任务发现（必须有真实来源；禁凭空造缺陷）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def discover(*, limit: int = 40) -> dict:
    findings = []

    # 1) Software: pending handoffs, open titan engines, feature gaps
    try:
        from aos_nexus_handoff import list_pending
        for h in list_pending(limit=10).get('handoffs', []):
            findings.append({
                'source': 'nexus.handoff',
                'category': 'software',
                'title': f"待接手：{h.get('from')}→{h.get('to')} {(h.get('2_goal') or '')[:60]}",
                'evidence': {'handoff_id': h.get('id'), 'status': h.get('status')},
                'fingerprint': f"handoff:{h.get('id')}",
            })
    except Exception as e:
        findings.append({'source': 'discover.error', 'category': 'infra',
                         'title': f'handoff scan error: {e}', 'evidence': {}, 'fingerprint': f'err:handoff'})

    try:
        from aos_titan_goal import list_engines
        for e in list_engines(limit=8):
            if e.get('status') == 'completed':
                continue
            pr = e.get('progress') or {}
            open_n = (pr.get('milestones_total') or 0) - (pr.get('milestones_done') or 0)
            if open_n > 0 or e.get('parallel_ready'):
                findings.append({
                    'source': 'titan.engine',
                    'category': 'software',
                    'title': f"未完成工程：{(e.get('objective') or '')[:70]}",
                    'evidence': {'engine': e.get('id'), 'progress': pr},
                    'fingerprint': f"engine:{e.get('id')}",
                })
    except Exception:
        pass

    try:
        from aos_rd import refresh_backlog
        # read-only refresh if available
        bl = refresh_backlog('veltrix') if callable(refresh_backlog) else {}
        items = bl if isinstance(bl, list) else (bl.get('items') or bl.get('backlog') or [])
        for it in (items or [])[:8]:
            if isinstance(it, dict):
                fid = it.get('id') or it.get('title') or str(it)[:40]
                findings.append({
                    'source': 'aos.rd.backlog',
                    'category': 'software',
                    'title': f"研发积压：{(it.get('title') or it.get('summary') or fid)[:80]}",
                    'evidence': {'item': {k: it.get(k) for k in list(it)[:8]}},
                    'fingerprint': f"rd:{fid}",
                })
    except Exception:
        pass

    # 2) Infra: resource pressure, AI pending, telegram status
    try:
        import resources
        snap = resources.snapshot()
        mem = snap.get('memory') if isinstance(snap, dict) else {}
        level = (mem or {}).get('level') if isinstance(mem, dict) else None
        if level in ('warn', 'critical'):
            findings.append({
                'source': 'resources.snapshot',
                'category': 'infra',
                'title': f'主机资源压力：{level}',
                'evidence': {'level': level, 'parallelism': (mem or {}).get('parallelism')},
                'fingerprint': f'resource:{level}:{now()[:13]}',  # hourly bucket
            })
    except Exception:
        pass

    try:
        from aos_nexus_bus import offline_pending
        for a in ('cursor', 'codex', 'deepseek'):
            n = int(offline_pending(a).get('pending') or 0)
            if n >= 5:
                findings.append({
                    'source': 'nexus.bus',
                    'category': 'infra',
                    'title': f'{a} 待读消息积压 {n}',
                    'evidence': {'agent': a, 'pending': n},
                    'fingerprint': f'bus_backlog:{a}',
                })
    except Exception:
        pass

    # 3) Knowledge: underused caps, missing feature registry usage
    try:
        from aos_cortex_registry import list_capabilities, scan_host
        scan_host()
        for c in list_capabilities(underused_only=True).get('items', [])[:5]:
            findings.append({
                'source': 'cortex.capabilities',
                'category': 'knowledge',
                'title': f"能力未充分利用：{c.get('name')}",
                'evidence': {'cap_id': c.get('id'), 'how': c.get('how')},
                'fingerprint': f"underused:{c.get('id')}",
            })
    except Exception:
        pass

    # 4) Evolution / self
    try:
        from aos_cortex_cognition import attention_tick
        att = attention_tick().get('attention') or {}
        focus = att.get('focus')
        if focus and focus.get('kind') != 'underused_cap':
            findings.append({
                'source': 'cortex.attention',
                'category': 'project_opportunity',
                'title': f"注意力建议：{focus.get('title')}",
                'evidence': focus,
                'fingerprint': f"attn:{focus.get('kind')}:{focus.get('id')}",
            })
    except Exception:
        pass

    # Deduplicate by fingerprint within this scan
    seen = set()
    uniq = []
    for f in findings:
        fp = f.get('fingerprint') or f.get('title')
        if fp in seen:
            continue
        seen.add(fp)
        f['discovered_at'] = now()
        f['discoverer'] = 'sentinel'
        uniq.append(f)
        if len(uniq) >= limit:
            break

    return {'ok': True, 'n': len(uniq), 'findings': uniq, 'at': now()}
