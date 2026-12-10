#!/usr/bin/env python3
"""PARADOX P9 · 自主质疑非安全架构假设（建议级；不擅自删数据/降安全）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'paradox' / 'challenges'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def audit_assumptions() -> dict:
    findings = []
    # 未使用能力
    try:
        from aos_cortex_registry import list_capabilities
        caps = list_capabilities() if callable(list_capabilities) else {}
        items = caps.get('capabilities') or caps.get('items') or []
        if isinstance(items, list) and len(items) > 40:
            findings.append({
                'kind': 'possible_unused_capability_bloat',
                'n': len(items),
                'suggest': '审查长期未 mark_used 的能力，考虑归档而非删除数据',
            })
    except Exception as e:
        findings.append({'kind': 'registry_unread', 'error': str(e)[:80]})
    # 重复建设
    try:
        from aos_nexus_features import load, anti_duplication_gate
        reg = load('veltrix-aos')
        n = len(reg.get('features') or {})
        findings.append({'kind': 'features_registered', 'n': n,
                         'suggest': '新功能先走 anti_duplication_gate'})
        # 探针
        g = anti_duplication_gate('veltrix-aos', 'paradox parallel world manager')
        findings.append({'kind': 'dupe_probe', 'decision': g.get('decision'), 'reason': g.get('reason')})
    except Exception as e:
        findings.append({'kind': 'features_error', 'error': str(e)[:80]})
    # 模块膨胀：Bridge aos_*.py 数量
    bridge = Path(__file__).resolve().parent
    aos_n = len(list(bridge.glob('aos_*.py')))
    if aos_n > 80:
        findings.append({
            'kind': 'module_count_high',
            'n': aos_n,
            'suggest': '评估是否过度设计；建议合并门面而非继续平行造轮',
        })
    # 安全：明确不可碰
    findings.append({
        'kind': 'safety_boundary',
        'suggest': '不得未经授权删除重要数据或修改最高安全策略 / HARD_RISK',
        'severity': 'hard',
    })
    doc = {
        'schema': 'veltrix.paradox.question/v1',
        'at': now(),
        'findings': findings,
        'actions_authorized': False,
        'note': '仅建议；删除/合并须用户批准',
    }
    OUT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = OUT / f"Q-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    path.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    path.chmod(0o600)
    return {'ok': True, 'audit': doc, 'receipt': str(path)}
