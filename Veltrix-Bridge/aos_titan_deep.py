#!/usr/bin/env python3
"""TITAN T3 · Deep Engineering 八层攻坚（禁无限重试）。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
SIEGE = ROOT / 'aos' / 'titan' / 'siege'

LAYERS = (
    'L1_diagnose', 'L2_multi_proposal', 'L3_isolate_experiment',
    'L4_evidence_compare', 'L5_converge', 'L6_implement',
    'L7_independent_accept', 'L8_experience',
)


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


def start_siege(problem: str, *, project_id: str, evidence: dict | None = None,
                max_retries: int = 3) -> dict:
    sid = 'SG-' + uuid.uuid4().hex[:10]
    evidence = evidence or {}
    siege = {
        'schema': 'veltrix.titan.siege/v1',
        'id': sid,
        'project_id': project_id,
        'problem': problem,
        'max_retries': max_retries,
        'retries': 0,
        'layers': {k: {'status': 'pending', 'result': None} for k in LAYERS},
        'status': 'active',
        'created_at': now(),
        'updated_at': now(),
    }
    # L1
    siege['layers']['L1_diagnose'] = {
        'status': 'done',
        'result': {
            'symptoms': evidence.get('symptoms') or ['user_reported'],
            'logs': evidence.get('logs') or [],
            'env': evidence.get('env') or {},
            'hypothesis': evidence.get('hypothesis') or 'need_isolated_repro',
        },
    }
    # L2 multi proposal
    from aos_titan_arch import propose_architectures
    props = propose_architectures(problem, evidence)
    siege['layers']['L2_multi_proposal'] = {
        'status': 'done',
        'result': props,
    }
    # L3-L5 recorded as plan until experiments run
    siege['layers']['L3_isolate_experiment'] = {
        'status': 'ready',
        'result': {'workspace_policy': 'isolated branch/worktree only', 'budget_fixed': True},
    }
    siege['layers']['L4_evidence_compare'] = {'status': 'pending', 'result': None}
    siege['layers']['L5_converge'] = {
        'status': 'ready',
        'result': {'selected': props.get('selected'), 'rule': 'evidence_not_vote'},
    }
    siege['layers']['L6_implement'] = {'status': 'pending', 'result': None}
    siege['layers']['L7_independent_accept'] = {
        'status': 'pending',
        'result': {'rule': 'implementer != acceptor'},
    }
    siege['layers']['L8_experience'] = {'status': 'pending', 'result': None}
    _write(SIEGE / f'{sid}.json', siege)
    try:
        from aos_titan_team import form_team
        form_team(project_id, phase='siege')
    except Exception:
        pass
    return {'ok': True, 'siege': siege}


def record_experiment(siege_id: str, *, scheme: str, success: bool,
                      metrics: dict | None = None, notes: str = '') -> dict:
    p = SIEGE / f'{siege_id}.json'
    if not p.is_file():
        return {'ok': False, 'error': 'not_found'}
    siege = json.loads(p.read_text(encoding='utf-8'))
    if siege.get('retries', 0) >= siege.get('max_retries', 3) and not success:
        siege['status'] = 'blocked_change_strategy'
        siege['layers']['L4_evidence_compare'] = {
            'status': 'failed',
            'result': {'note': '连续失败，禁止同策略重试，需改变诊断'},
        }
        _write(p, siege)
        return {'ok': False, 'error': 'retry_budget_exhausted', 'siege': siege}
    siege['retries'] = int(siege.get('retries') or 0) + 1
    layer = siege['layers'].setdefault('L4_evidence_compare', {'status': 'pending', 'result': {}})
    result = layer.get('result') or {}
    if not isinstance(result, dict):
        result = {}
    trials = result.setdefault('trials', [])
    trials.append({'scheme': scheme, 'success': success, 'metrics': metrics or {},
                   'notes': notes, 'at': now()})
    layer['status'] = 'done'
    layer['result'] = result
    if success:
        siege['layers']['L5_converge'] = {
            'status': 'done',
            'result': {'winner': scheme, 'metrics': metrics or {}},
        }
    siege['updated_at'] = now()
    _write(p, siege)
    return {'ok': True, 'siege': siege}


def complete_siege(siege_id: str, *, implement_note: str, accept_ok: bool,
                   root_cause: str, failed_schemes: list | None = None,
                   success_scheme: str | None = None) -> dict:
    p = SIEGE / f'{siege_id}.json'
    if not p.is_file():
        return {'ok': False, 'error': 'not_found'}
    siege = json.loads(p.read_text(encoding='utf-8'))
    siege['layers']['L6_implement'] = {
        'status': 'done' if implement_note else 'failed',
        'result': {'note': implement_note},
    }
    siege['layers']['L7_independent_accept'] = {
        'status': 'done' if accept_ok else 'failed',
        'result': {'accepted': accept_ok},
    }
    exp = {
        'root_cause': root_cause,
        'failed': failed_schemes or [],
        'success': success_scheme,
        'conditions': 'isolated_verified',
    }
    siege['layers']['L8_experience'] = {'status': 'done', 'result': exp}
    siege['status'] = 'completed' if accept_ok else 'failed'
    siege['updated_at'] = now()
    _write(p, siege)
    try:
        from aos_nexus_memory import put
        put('experience', {'kind': 'titan_siege', **exp, 'problem': siege.get('problem')},
            project_id=siege.get('project_id'), source='ai_suggestion', agent='system',
            tags=['titan', 'siege'])
        from aos_experience import record as exp_record
        # optional
    except Exception:
        pass
    return {'ok': True, 'siege': siege}
