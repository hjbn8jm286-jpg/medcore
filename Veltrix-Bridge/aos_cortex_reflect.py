#!/usr/bin/env python3
"""CORTEX C6 · 反事实分析与自我反思（证据驱动，非自评）。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
REFL = ROOT / 'aos' / 'cortex' / 'reflections'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def reflect_task(*, objective: str, evidence: dict, used_ai: list | None = None,
                 used_tools: list | None = None, level: str | None = None) -> dict:
    used_ai = used_ai or []
    used_tools = used_tools or []
    findings = []

    # simpler path?
    if level in ('L5', 'L6') and evidence.get('lines_changed', 0) < 20 and evidence.get('tests_passed'):
        findings.append({'q': '更简单实现?', 'a': '可能可用更低层级；下次优先 L2/L3', 'severity': 'small_diff'})
    # unnecessary AI?
    if len(used_ai) >= 3 and evidence.get('single_module'):
        findings.append({'q': '不必要的 AI?', 'a': '三 AI 可能过度；单模块优先单 AI', 'severity': 'ai_count'})
    # duplication?
    try:
        from aos_nexus_features import anti_duplication_gate
        g = anti_duplication_gate('veltrix-aos', objective)
        if g.get('decision') == 'reuse':
            findings.append({'q': '重复开发?', 'a': f"风险：{g.get('reason')}", 'severity': 'feature_registry'})
        else:
            findings.append({'q': '重复开发?', 'a': '门禁未阻断新建', 'evidence': g.get('decision')})
    except Exception as e:
        findings.append({'q': '重复开发?', 'a': f'检查失败 {e}', 'evidence': 'error'})

    # missed tools?
    try:
        from aos_cortex_registry import list_capabilities
        unused = list_capabilities(underused_only=True).get('items') or []
        if unused:
            findings.append({
                'q': '遗漏可用工具?',
                'a': f"仍有 underused：{unused[0]['name']}",
                'evidence': unused[0]['id'],
            })
    except Exception:
        pass

    # cost / failure
    if evidence.get('retries', 0) > 2:
        findings.append({'q': '可避免失败?', 'a': '重试偏多，应改诊断策略', 'evidence': evidence.get('retries')})

    reusable = []
    if evidence.get('tests_passed') and used_tools:
        reusable.append({'skill_hint': 'verified_tool_chain', 'tools': used_tools})

    rid = 'RF-' + uuid.uuid4().hex[:10]
    doc = {
        'schema': 'veltrix.cortex.reflect/v1',
        'id': rid,
        'objective': objective,
        'level': level,
        'used_ai': used_ai,
        'used_tools': used_tools,
        'evidence': evidence,
        'findings': findings,
        'reusable': reusable,
        'at': now(),
        'note': '不得仅凭 AI 自评认定提升',
    }
    _write(REFL / f'{rid}.json', doc)
    try:
        from aos_nexus_memory import put
        put('experience', {'kind': 'cortex_reflect', 'id': rid, 'findings': findings[:5]},
            source='ai_suggestion', agent='system', tags=['cortex', 'reflect'])
    except Exception:
        pass
    return {'ok': True, 'reflection': doc}
