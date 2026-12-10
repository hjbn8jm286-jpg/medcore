#!/usr/bin/env python3
"""VELTRIX AOS Command Center —— 真实数据聚合（不造假数字）。

复用 cognitive.dashboard / resources / flow / lease / aos_* 模块。
输出 JSON 供 SwiftUI / 远程入口 / CLI 消费。
"""
from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'command-center'


def now():
    return datetime.now(timezone.utc).isoformat()


def _safe(label, fn):
    try:
        return fn()
    except Exception as exc:  # noqa: BLE001
        return {'_error': label + ': ' + str(exc)[:200]}


def build():
    import aos_circuit
    import aos_control
    import aos_cost
    import aos_modes
    import cognitive
    import flow
    import lease
    import resources

    control = _safe('control', aos_control.status)
    cost = _safe('cost', aos_cost.snapshot)
    circuit = _safe('circuit', aos_circuit.status)
    cog = _safe('cognitive', cognitive.dashboard)
    gate = _safe('gate', resources.gate)
    pressure = _safe('pressure', resources.pressure)
    leases = _safe('leases', lease.list_all)
    modes = aos_modes.MODES

    flow_doc = _safe('flow', flow.load)
    flow_view = {}
    if isinstance(flow_doc, dict) and 'tasks' in flow_doc:
        by = {}
        for t in flow_doc['tasks'].values():
            by[t['state']] = by.get(t['state'], 0) + 1
        recent = sorted(flow_doc['tasks'].values(), key=lambda t: t.get('updated_at') or '', reverse=True)[:15]
        flow_view = {
            'paused': flow_doc.get('paused'),
            'by_state': by,
            'recent': [{'id': t['id'][:8], 'state': t['state'], 'priority': t.get('priority'),
                        'objective': (t.get('objective') or '')[:120],
                        'aos_mode': t.get('aos_mode')} for t in recent],
        }
    else:
        flow_view = flow_doc

    # decisions latest
    latest_decision = None
    dec = ROOT / 'aos' / 'decisions' / 'LATEST.json'
    if dec.is_file():
        try:
            latest_decision = json.loads(dec.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            latest_decision = {'_error': 'decision parse failed'}

    inspector_latest = None
    insp = ROOT / 'aos' / 'inspector' / 'LATEST.json'
    if insp.is_file():
        try:
            inspector_latest = json.loads(insp.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            inspector_latest = {'_error': 'inspector parse failed'}

    providers = []
    systems = []
    if isinstance(cog, dict):
        providers = cog.get('providers') or []
        systems = cog.get('systems') or []

    payload = {
        'at': now(),
        'title': 'VELTRIX AOS Command Center',
        'overview': {
            'pressure': pressure if isinstance(pressure, dict) else pressure,
            'gate': gate if isinstance(gate, dict) else gate,
            'nodes_online': sum(1 for s in systems if s.get('online')) if isinstance(systems, list) else 'unknown',
            'nodes_total': len(systems) if isinstance(systems, list) else 'unknown',
            'ai_connected': [p.get('id') for p in providers if p.get('connected')] if isinstance(providers, list) else [],
            'ai_handoff': [p.get('id') for p in providers if not p.get('connected')] if isinstance(providers, list) else [],
            'flow_paused': flow_view.get('paused') if isinstance(flow_view, dict) else None,
            'circuit_open': circuit.get('open_count') if isinstance(circuit, dict) else 'unknown',
            'money_usd': cost.get('money_usd') if isinstance(cost, dict) else 'unknown',
            'tokens': cost.get('tokens') if isinstance(cost, dict) else 'unknown',
        },
        'workspaces': {
            'ai': {'providers': providers},
            'systems': {'nodes': systems, 'leases': leases},
            'resources': {'pressure': pressure, 'gate': gate, 'control': control},
            'tasks': flow_view,
            'modes': {'catalog': {k: v['name'] for k, v in modes.items()}, 'latest_decision': latest_decision},
            'memory_note': '使用 memory.py list/search；本聚合不重复灌日志',
            'security': {
                'approvals': cog.get('approvals') if isinstance(cog, dict) else [],
                'emergency_stop': 'python3 aos_control.py stop --confirm',
            },
            'cost': cost,
            'recovery': circuit,
            'inspector': inspector_latest,
        },
        'honesty': {
            'no_fake_stats': True,
            'unknown_fields': ['money_usd', 'tokens', 'subscription_quota'],
            'windows_note': 'Windows VM 可能 running 但 worker offline（无 prlctl exec）',
        },
    }
    return payload


def save(payload):
    OUT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = OUT / 'LATEST.json'
    path.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding='utf-8')
    # compact overview for shell / remote
    overview_path = OUT / 'OVERVIEW.txt'
    o = payload['overview']
    lines = [
        'VELTRIX AOS Command Center @ ' + payload['at'],
        'pressure={level} free={free}% swap={swap} parallelism={par}'.format(
            level=(o.get('pressure') or {}).get('level'),
            free=(o.get('pressure') or {}).get('free_percent'),
            swap=(o.get('pressure') or {}).get('swap_percent'),
            par=(o.get('gate') or {}).get('parallelism'),
        ),
        'nodes={online}/{total} ai_connected={ai} handoff={ho}'.format(
            online=o.get('nodes_online'), total=o.get('nodes_total'),
            ai=','.join(o.get('ai_connected') or []) or '-',
            ho=','.join(o.get('ai_handoff') or []) or '-',
        ),
        'flow_paused={fp} circuit_open={co} money={m} tokens={t}'.format(
            fp=o.get('flow_paused'), co=o.get('circuit_open'),
            m=o.get('money_usd'), t=o.get('tokens'),
        ),
        'json=' + str(path),
    ]
    overview_path.write_text('\n'.join(lines) + '\n', encoding='utf-8')
    return path


def main(argv=None):
    parser = argparse.ArgumentParser(description='AOS Command Center')
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('build')
    sub.add_parser('overview')
    a = parser.parse_args(argv)
    payload = build()
    path = save(payload)
    if a.action == 'overview':
        print((OUT / 'OVERVIEW.txt').read_text(encoding='utf-8'))
        return
    print(json.dumps({'saved': str(path), 'overview': payload['overview']}, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
