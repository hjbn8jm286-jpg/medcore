#!/usr/bin/env python3
"""CORTEX C17 · 全域潜力评估（可计数指标，禁止虚构百分比）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'cortex' / 'potential.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def scorecard() -> dict:
    from aos_cortex_registry import load as load_caps, list_capabilities
    caps = load_caps().get('items') or {}
    discovered = len(caps)
    verified = sum(1 for c in caps.values() if c.get('status') in ('verified', 'wired', 'active'))
    wired = sum(1 for c in caps.values() if c.get('status') in ('wired', 'active'))
    active = sum(1 for c in caps.values() if c.get('status') == 'active' or c.get('last_used'))
    underused = list_capabilities(underused_only=True).get('n', 0)

    flows_prod = list((ROOT / 'aos' / 'cortex' / 'workflows' / 'production').glob('*.json')) if (ROOT / 'aos' / 'cortex' / 'workflows' / 'production').is_dir() else []
    skills_prod = list((ROOT / 'aos' / 'cortex' / 'skills' / 'production').glob('*.json')) if (ROOT / 'aos' / 'cortex' / 'skills' / 'production').is_dir() else []

    # task evidence from receipts
    accept_nexus = ROOT / 'aos' / 'receipts' / 'nexus-n8' / 'acceptance.json'
    accept_titan = ROOT / 'aos' / 'receipts' / 'titan-t11' / 'acceptance.json'
    handoff_ok = 0
    dupe_blocks = 0
    try:
        from aos_nexus_handoff import list_pending
        # count accepted packs on disk
        hdir = ROOT / 'aos' / 'nexus' / 'handoffs'
        if hdir.is_dir():
            for p in hdir.glob('*.json'):
                try:
                    if json.loads(p.read_text()).get('status') == 'accepted':
                        handoff_ok += 1
                except Exception:
                    pass
    except Exception:
        pass
    try:
        exp = ROOT / 'aos' / 'nexus' / 'memory' / 'experience'
        if exp.is_dir():
            for p in exp.glob('*.jsonl'):
                for line in p.read_text(encoding='utf-8').splitlines():
                    if 'anti_dupe' in line and 'reuse' in line:
                        dupe_blocks += 1
    except Exception:
        pass

    gaps = []
    if underused:
        gaps.append({'gap': 'underused_capabilities', 'n': underused})
    if not flows_prod:
        gaps.append({'gap': 'no_production_workflows_yet', 'n': 0})
    # host missing tools
    for cid, c in caps.items():
        if c.get('kind') == 'toolchain' and c.get('status') == 'offline':
            gaps.append({'gap': f"missing_tool:{c.get('name')}", 'n': 1})

    card = {
        'schema': 'veltrix.cortex.potential/v1',
        'at': now(),
        'counts': {
            'discovered_capabilities': discovered,
            'verified_capabilities': verified,
            'wired_capabilities': wired,
            'used_capabilities': active,
            'underused_capabilities': underused,
            'composable_workflows_production': len(flows_prod),
            'skills_production': len(skills_prod),
            'handoffs_accepted': handoff_ok,
            'anti_dupe_reuse_signals': dupe_blocks,
        },
        'evidence_files': {
            'nexus_accept': accept_nexus.is_file(),
            'titan_accept': accept_titan.is_file(),
        },
        'gaps': gaps[:30],
        'note': '仅计数与证据路径；无「潜力开发百分比」',
    }
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(card, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return {'ok': True, 'card': card}
