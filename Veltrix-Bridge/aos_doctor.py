#!/usr/bin/env python3
"""VELTRIX AOS 一键体检：本机可测项汇总（不启新 VM、不碰生产 MedCore）。"""
from __future__ import annotations

import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OUT = Path.home() / 'Veltrix-Workspace' / 'aos' / 'receipts' / 'doctor'


def now():
    return datetime.now(timezone.utc).isoformat()


def run_json(args):
    try:
        p = subprocess.run([sys.executable, *args], cwd=str(ROOT),
                           capture_output=True, text=True, timeout=60)
        if p.returncode != 0:
            return {'ok': False, 'error': (p.stderr or p.stdout or '')[:300]}
        return json.loads(p.stdout)
    except Exception as exc:  # noqa: BLE001
        return {'ok': False, 'error': str(exc)[:300]}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    report = {'at': now(), 'checks': {}}

    report['checks']['resources_gate'] = run_json(['resources.py', 'gate'])
    report['checks']['cost_gate'] = run_json(['aos_cost.py', 'gate'])
    report['checks']['modes_list_len'] = None
    try:
        import aos_modes
        report['checks']['modes_count'] = len(aos_modes.MODES)
    except Exception as exc:  # noqa: BLE001
        report['checks']['modes_error'] = str(exc)[:160]

    try:
        import ai_hub
        ais = []
        for aid, a in ai_hub.ADAPTERS_BY_ID.items():
            ais.append({
                'id': aid,
                'priority': a.priority,
                'mode': a.call_mode,
                'ready': bool(a.automatic_ready()),
            })
        ais.sort(key=lambda r: (r['priority'] is None, r['priority'] or 99))
        report['checks']['ai'] = ais
        report['checks']['fallback'] = ai_hub.FALLBACK_CHAIN
    except Exception as exc:  # noqa: BLE001
        report['checks']['ai_error'] = str(exc)[:160]

    try:
        import urllib.request
        with urllib.request.urlopen('http://127.0.0.1:8802/health', timeout=2) as r:
            report['checks']['vosd'] = json.loads(r.read().decode())
    except Exception as exc:  # noqa: BLE001
        report['checks']['vosd'] = {'ok': False, 'error': str(exc)[:160]}

    report['checks']['phoenix_verify'] = run_json(['phoenix.py', 'verify', '--tag', 'daily'])
    report['checks']['force_vm_start'] = (
        Path.home() / 'Veltrix-Workspace' / 'aos' / 'control' / 'FORCE_VM_START'
    ).is_file()
    report['checks']['user_guide'] = (
        Path.home() / 'Veltrix-Workspace' / 'aos' / 'reports' / 'AOS-USER-GUIDE.md'
    ).is_file()

    path = OUT / 'LATEST.json'
    path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps(report, ensure_ascii=False, indent=2))
    print('saved', path)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
