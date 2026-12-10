#!/usr/bin/env python3
"""P6 · 定时采样：双窗口稳定性 + 生产力指标刷新（不宣告 PASS）。"""
from __future__ import annotations

import json
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
RECEIPT = ROOT / 'aos' / 'receipts' / 'genesis'
LOG = ROOT / 'aos' / 'genesis' / 'stability' / 'sampler.log'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def run_once() -> dict:
    from aos_stability_watch import sample_all
    from aos_genesis import productivity_snapshot

    stab = sample_all()
    metrics = productivity_snapshot()
    filled = (metrics.get('p6') or {}).get('filled')
    total = (metrics.get('p6') or {}).get('total')
    row = {
        'schema': 'veltrix.genesis.p6_sample/v1',
        'at': now(),
        'stability': {
            'ok': stab.get('ok'),
            'n': stab.get('n'),
            'results': [
                {
                    'watch_id': r.get('watch_id'),
                    'status': r.get('status'),
                    'verdict': r.get('verdict'),
                    'incidents_n': r.get('incidents_n'),
                }
                for r in (stab.get('results') or [])
            ],
        },
        'metrics_filled': f'{filled}/{total}',
        'note': '采样≠验收 PASS；窗口未到期禁止 PASS',
    }
    RECEIPT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = RECEIPT / 'P6-LAST-SAMPLE.json'
    path.write_text(json.dumps(row, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    LOG.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with LOG.open('a', encoding='utf-8') as f:
        f.write(json.dumps({
            'at': row['at'], 'n': stab.get('n'), 'filled': filled,
        }, ensure_ascii=False) + '\n')
    return row


if __name__ == '__main__':
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'once'
    if cmd in ('once', 'sample', 'tick'):
        print(json.dumps(run_once(), ensure_ascii=False, indent=2))
    else:
        print(json.dumps({'ok': False, 'error': 'usage: aos_p6_sampler.py once'}, ensure_ascii=False))
        raise SystemExit(2)
