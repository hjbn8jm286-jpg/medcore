#!/usr/bin/env python3
"""PARADOX P6 · 能力基因库（复用 CORTEX cells/skills，组合须真实验证）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def register_gene(*, name: str, description: str, inputs: list, outputs: list,
                  deps: list | None = None, cost: str = 'low', risk: str = 'low',
                  tests: list | None = None, scenarios: list | None = None,
                  failure_when: list | None = None) -> dict:
    from aos_cortex_cells import register_cell
    r = register_cell(
        name=name, cap_id=f'paradox.gene.{name}',
        inputs=inputs, outputs=outputs, deps=deps or [], risk=risk, cost=cost,
        acceptance=tests or ['produces_declared_output'],
    )
    cell = (r.get('cell') or {})
    gene = {
        'schema': 'veltrix.paradox.gene/v1',
        'cell_id': cell.get('id'),
        'name': name,
        'description': description[:400],
        'inputs': inputs,
        'outputs': outputs,
        'deps': deps or [],
        'permission_boundary': 'inherits_charter_hard_risk',
        'cost': cost,
        'risk': risk,
        'tests': tests or [],
        'history': [],
        'scenarios': scenarios or [],
        'failure_when': failure_when or [],
        'at': now(),
    }
    return {'ok': bool(r.get('ok')), 'gene': gene, 'cell': cell}


def compose(name: str, gene_cell_ids: list, *, goal: str) -> dict:
    from aos_cortex_cells import compose_workflow, run_workflow
    c = compose_workflow(name, gene_cell_ids, goal=goal)
    if not c.get('ok'):
        return c
    wid = (c.get('workflow') or {}).get('id')
    # 真实验证
    run = run_workflow(wid, promote_on_pass=False)
    return {
        'ok': bool(run.get('ok')),
        'workflow': c.get('workflow'),
        'verification': run,
        'note': '未经验证不得进生产',
        'at': now(),
    }
