#!/usr/bin/env python3
"""OMNIVERSE O9 · Digital Capability Graph（真实节点，不盲目刷数量）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
GRAPH = ROOT / 'aos' / 'omniverse' / 'capability_graph.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def build() -> dict:
    nodes = []
    edges = []

    def add(nid, kind, **kw):
        nodes.append({'id': nid, 'kind': kind, 'at': now(), **kw})

    add('host:macos', 'device', name='macOS Host', status='online',
        capabilities=['compute', 'git', 'telegram_poll'], cost='local')
    add('channel:telegram', 'channel', name='Telegram', status='active',
        capabilities=['nl', 'voice', 'menu', 'approval', 'media'])
    add('ai:cursor', 'agent', capabilities=['code'])
    add('ai:codex', 'agent', capabilities=['code', 'review'])
    add('ai:deepseek', 'agent', capabilities=['analysis'])
    add('sys:liberty', 'module', capabilities=['nl', 'freedom'])
    add('sys:vitalis', 'module', capabilities=['qi', 'blood', 'cycle'])
    add('sys:paradox', 'module', capabilities=['worlds', 'counterfactual'])
    add('sys:matrix', 'module', capabilities=['interconnect_110'])
    # MATRIX
    try:
        rep = json.loads((ROOT / 'aos/receipts/matrix/MATRIX-REPORT.json').read_text())
        c = rep.get('counts') or {}
        add('evidence:matrix', 'evidence',
            pass_complete=c.get('pass_complete'), paths_total=c.get('paths_total'),
            reliability='last_report')
        edges.append({'from': 'sys:matrix', 'to': 'evidence:matrix', 'rel': 'validated_by'})
    except Exception:
        add('evidence:matrix', 'evidence', status='unread')

    # apps registry
    try:
        from aos_omniverse_computer import registry
        reg = registry()
        for a in (reg.get('actions') or [])[:12]:
            aid = f"app:{(a.get('app') or 'x').lower()}"
            add(aid, 'application', name=a.get('app'), risk=a.get('risk'),
                verified=a.get('verified'), capabilities=[a.get('action')])
            edges.append({'from': 'host:macos', 'to': aid, 'rel': 'can_invoke'})
    except Exception as e:
        add('app:error', 'application', error=str(e)[:80])

    # gateway devices
    try:
        from aos_omniverse_gateway import status as gw
        g = gw()
        add('gateway:mobile', 'gateway', devices_n=g.get('devices_n'),
            public_ssh_exposed=False)
        edges.append({'from': 'gateway:mobile', 'to': 'host:macos', 'rel': 'controls_when_online'})
    except Exception:
        pass

    edges += [
        {'from': 'channel:telegram', 'to': 'sys:liberty', 'rel': 'routes_nl'},
        {'from': 'sys:liberty', 'to': 'ai:cursor', 'rel': 'may_dispatch'},
        {'from': 'sys:paradox', 'to': 'sys:vitalis', 'rel': 'budget_gated_by'},
    ]

    doc = {
        'schema': 'veltrix.omniverse.graph/v1',
        'at': now(),
        'nodes': nodes,
        'edges': edges,
        'n_nodes': len(nodes),
        'n_edges': len(edges),
        'note': '只登记有实际意义的关系；不刷节点数',
    }
    GRAPH.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    GRAPH.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    try:
        GRAPH.chmod(0o600)
    except OSError:
        pass
    return doc


def summary_zh() -> str:
    g = build()
    return (
        f"【能力图谱】节点 {g.get('n_nodes')} · 关系 {g.get('n_edges')}\n"
        f"· 含主机/Telegram/三AI/LIBERTY/VITALIS/PARADOX/MATRIX/应用动作\n"
        f"· 更新于 {(g.get('at') or '')[:19]}"
    )
