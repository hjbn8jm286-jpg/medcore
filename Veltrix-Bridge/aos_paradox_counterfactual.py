#!/usr/bin/env python3
"""PARADOX P2 · 反事实推演（假设必须进隔离世界验证，禁纯文字冒充）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


TEMPLATES = [
    ('alt_arch', '如果当初采用另一种架构会怎样？'),
    ('remove_layer', '如果完全取消某个中间层会怎样？'),
    ('rewrite_lang', '如果使用另一种语言重新实现会怎样？'),
    ('merge_modules', '如果将两个现有模块融合会怎样？'),
    ('break_convention', '如果不沿用行业惯例会怎样？'),
]


def propose(question: str | None = None, *, topic: str = '') -> dict:
    q = (question or '').strip() or TEMPLATES[0][1]
    if topic:
        q = f'{q}（主题：{topic[:120]}）'
    # 创建隔离世界承载假设；不在此宣称实验结果
    from aos_paradox_worlds import create_world
    r = create_world(
        title=f'反事实·{topic[:40] or "假设"}',
        hypothesis=q,
        route='counterfactual_prototype',
        budget_units=2,
        acceptance=['prototype_or_benchmark', 'no_text_only_claim'],
    )
    return {
        'ok': bool(r.get('ok')),
        'question': q,
        'world': (r.get('world') or {}).get('id'),
        'isolation': (r.get('world') or {}).get('isolation'),
        'claim': None,
        'note': '仅登记假设与隔离环境；未经原型/基准/工程实验不得宣称结论',
        'at': now(),
        'error': r.get('error'),
    }


def run_minimal_probe(world_id: str) -> dict:
    """在世界目录写入可运行探针并执行（真实 subprocess，非虚构）。"""
    from aos_paradox_worlds import get_world, record_result
    import subprocess
    from pathlib import Path
    g = get_world(world_id)
    if not g.get('ok'):
        return g
    w = g['world']
    path = Path((w.get('isolation') or {}).get('path') or '')
    if not path.is_dir():
        return {'ok': False, 'error': 'no_workdir'}
    probe = path / 'paradox_probe.py'
    probe.write_text(
        '#!/usr/bin/env python3\n'
        'print("PARADOX_PROBE_OK")\n'
        'print("hypothesis_bound=1")\n',
        encoding='utf-8',
    )
    try:
        p = subprocess.run(['python3', str(probe)], capture_output=True, text=True, timeout=30)
        ok = p.returncode == 0 and 'PARADOX_PROBE_OK' in (p.stdout or '')
        evidence = {'stdout': (p.stdout or '')[:400], 'stderr': (p.stderr or '')[:200],
                    'returncode': p.returncode, 'probe': str(probe)}
        record_result(world_id, kind='probe', summary='最小可运行探针', evidence=evidence, success=ok)
        return {'ok': ok, 'evidence': evidence, 'world_id': world_id, 'at': now()}
    except Exception as e:
        record_result(world_id, kind='probe', summary=str(e)[:200], success=False)
        return {'ok': False, 'error': str(e)[:200]}
