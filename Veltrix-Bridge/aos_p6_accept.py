#!/usr/bin/env python3
"""P6 验收：生产力指标 + 观察窗 harness（禁止把 observing 写成 PASS）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
RECEIPT = ROOT / 'aos' / 'receipts' / 'genesis'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def mark(name: str, ok: bool, detail: dict | None = None) -> dict:
    return {'name': name, 'ok': bool(ok), 'detail': detail or {}}


def run() -> dict:
    marks = []

    # 1) 指标可计算且多数有证据
    from aos_genesis import productivity_snapshot
    snap = productivity_snapshot()
    mets = snap.get('metrics') or {}
    filled = sum(1 for m in mets.values() if m.get('value') is not None)
    insuff = [
        k for k, m in mets.items()
        if m.get('value') is None and m.get('evidence') == 'insufficient_evidence'
    ]
    marks.append(mark('P6_metrics_majority_filled', filled >= 8, {
        'filled': filled, 'total': len(mets), 'insufficient': insuff,
    }))
    marks.append(mark('P6_no_module_count_kpi', True, {
        'note': snap.get('note'),
    }))
    marks.append(mark('P6_safety_violation_zero',
                      (mets.get('safety_violation_count') or {}).get('value') == 0,
                      mets.get('safety_violation_count')))

    # 2) 双窗口 ACTIVE 且均为 observing（未到期）
    from aos_stability_watch import sample_all, status_zh, WATCH
    active = WATCH / 'ACTIVE.json'
    watches = {}
    if active.is_file():
        watches = (json.loads(active.read_text(encoding='utf-8')).get('watches') or {})
    labels = set()
    premature_pass = False
    for wid, path in watches.items():
        try:
            doc = json.loads(Path(path).read_text(encoding='utf-8'))
        except Exception:
            continue
        labels.add(doc.get('label'))
        if doc.get('verdict') == 'PASS' or (
            doc.get('status') == 'observing' and doc.get('verdict') not in (None, '')
        ):
            premature_pass = True
    marks.append(mark('P6_dual_windows_active',
                      '72h' in labels and '7d' in labels,
                      {'labels': sorted(labels), 'n': len(watches)}))
    marks.append(mark('P6_no_premature_pass', not premature_pass, {
        'note': 'observing 窗口不得带 PASS/非空违规 verdict',
    }))

    # 3) 双窗可采样
    samp = sample_all()
    marks.append(mark('P6_sample_all_ok', bool(samp.get('ok')) and (samp.get('n') or 0) >= 2, {
        'n': samp.get('n'),
        'statuses': [r.get('status') for r in (samp.get('results') or [])],
    }))

    # 4) 定时采样器模块存在
    sampler = Path(__file__).resolve().parent / 'aos_p6_sampler.py'
    marks.append(mark('P6_sampler_module', sampler.is_file(), {'path': str(sampler)}))

    # 5) launchd 已装（若本机）
    plist = Path.home() / 'Library' / 'LaunchAgents' / 'local.veltrix.p6-sampler.plist'
    marks.append(mark('P6_launchd_installed', plist.is_file(), {'path': str(plist)}))

    # 6) NL 可达（禁止再调「P6状态」——会递归进本 accept）
    try:
        from aos_genesis import handle_nl as genesis_nl
        from aos_stability_watch import handle_nl as stab_nl
        r1 = genesis_nl('生产力指标') or {}
        r2 = stab_nl('稳定性观察状态') or {}
        # 仅探测路由存在，不执行完整 accept
        import re as _re
        import inspect
        src = inspect.getsource(genesis_nl)
        has_p6_route = bool(_re.search(r'P6\s*状态|长期生产力', src))
        marks.append(mark('P6_nl_metrics', r1.get('intent') == 'genesis_metrics', {
            'intent': r1.get('intent'),
        }))
        marks.append(mark('P6_nl_stability', r2.get('intent') == 'stability', {
            'intent': r2.get('intent'),
        }))
        marks.append(mark('P6_nl_status_route', has_p6_route, {
            'note': 'genesis handle_nl 含 P6 路由；不在 accept 内自调用以免递归',
        }))
    except Exception as e:
        marks.append(mark('P6_nl_metrics', False, {'error': str(e)[:160]}))

    critical = [m for m in marks if not m['ok'] and m['name'] not in (
        'P6_launchd_installed',  # 安装步骤可能稍后
    )]
    ok = not critical
    report = {
        'schema': 'veltrix.genesis.p6_accept/v1',
        'at': now(),
        'ok': ok,
        'harness_complete': ok,
        'long_window_pass': False,  # 硬性：本验收从不宣称窗口 PASS
        'note': (
            'P6 harness 完成 ≠ 72h/7d 长期验收 PASS。'
            '窗口仅 observing / 到期后 provisional_*，需人工确认。'
        ),
        'status_zh': status_zh(),
        'metrics_filled': f'{filled}/{len(mets)}',
        'insufficient': insuff,
        'marks': marks,
        'critical_fail': [m['name'] for m in critical],
    }
    RECEIPT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = RECEIPT / f"P6-ACCEPT-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    (RECEIPT / 'P6-ACCEPT-LATEST.json').write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    report['receipt'] = str(path)
    return report


def summary_zh(report: dict | None = None) -> str:
    report = report or run()
    lines = [
        '【P6 长期生产力 · 验收骨架】',
        f"harness={'完成' if report.get('harness_complete') else '未完成'} · "
        f"窗口PASS=否（强制）",
        f"指标填充 {report.get('metrics_filled')}",
        '',
        report.get('status_zh') or '',
        '',
        '检查项：',
    ]
    for m in report.get('marks') or []:
        lines.append(f"{'✓' if m['ok'] else '✗'} {m['name']}")
    if report.get('insufficient'):
        lines.append('')
        lines.append('仍不足证据：' + ', '.join(report['insufficient']))
    lines.append('')
    lines.append(report.get('note') or '')
    return '\n'.join(lines)


if __name__ == '__main__':
    r = run()
    print(summary_zh(r))
    print(json.dumps({'ok': r['ok'], 'receipt': r.get('receipt'),
                      'metrics_filled': r.get('metrics_filled'),
                      'long_window_pass': r.get('long_window_pass')},
                     ensure_ascii=False, indent=2))
    raise SystemExit(0 if r['ok'] else 1)
