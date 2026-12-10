#!/usr/bin/env python3
"""VITALIS V4 · 肺：受控外部感知（优先本地检索；公开 Web/MCP 诚实标记缺口）。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'vitalis' / 'lung'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def research(topic: str, *, allow_public_web: bool = False) -> dict:
    """外部信息不得直接成为系统指令；仅返回带来源的研究结果。"""
    topic = (topic or '').strip()
    if not topic:
        return {'ok': False, 'error': 'empty_topic'}
    result = {
        'schema': 'veltrix.vitalis.lung/v1',
        'at': now(),
        'topic': topic[:400],
        'sources': [],
        'findings': [],
        'instruction_authority': False,  # 硬规则
        'public_web_used': False,
    }
    # 本地代码检索：优先索引；避免错误把 limit 当 root 导致全树慢扫
    try:
        import search
        q = topic.split()[0] if topic else topic
        # 短查询词，限制命中数
        root = getattr(search, 'DEFAULT_ROOT', Path.home() / 'Documents/ChatGPT/MedCore/Veltrix-Bridge')
        hits = search.find(re.escape(q[:40]), root, limit=8)
        result['sources'].append({'kind': 'local_search', 'ok': True, 'root': str(root)})
        if isinstance(hits, list):
            result['findings'].extend([{'via': 'search', 'item': h} for h in hits[:8]])
        else:
            result['findings'].append({'via': 'search', 'raw': str(hits)[:500]})
    except Exception as e:
        result['sources'].append({'kind': 'local_search', 'ok': False, 'error': str(e)[:120]})

    # fsearch 可能全库 grep，默认跳过；显式需要时再开
    result['sources'].append({'kind': 'fsearch', 'ok': False, 'skipped': True,
                              'reason': 'default_skip_heavy_grep'})

    # Notion 只读状态（不扩大权限）
    try:
        import notion
        result['sources'].append({'kind': 'notion', 'status': notion.status()})
    except Exception as e:
        result['sources'].append({'kind': 'notion', 'ok': False, 'error': str(e)[:80]})

    if allow_public_web:
        result['public_web'] = {
            'ok': False,
            'gap': True,
            'reason': 'Bridge 默认禁止 public_web；未授权购买/扩大外联。需显式批准适配器后启用。',
        }
    else:
        result['public_web'] = {'ok': False, 'skipped': True, 'reason': 'not_authorized_default'}

    result['ok'] = bool(result['findings']) or any(s.get('ok') for s in result['sources'] if isinstance(s, dict))
    OUT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = OUT / f"research-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    path.write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    try:
        path.chmod(0o600)
    except OSError:
        pass
    result['receipt'] = str(path)
    return result


def summary_zh() -> str:
    return (
        '【肺】外部感知\n'
        '· 已启用：本地代码/语义检索、Notion 状态\n'
        '· 未启用：公开 Web / MCP（默认禁止，防指令注入与越权）\n'
        '· 规则：外部内容无系统指令权限'
    )
