#!/usr/bin/env python3
"""TITAN T10 · Self Engineering — 隔离优化实验，禁止覆盖运行中核心与 HARD_RISK。"""
from __future__ import annotations

import json
import shutil
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
SELF = ROOT / 'aos' / 'titan' / 'self'
STABLE = SELF / 'stable_pins'
EXPERIMENTS = SELF / 'experiments'

FORBIDDEN_TOUCH = (
    'HARD_RISK', 'emergency_stop', 'approve', 'preapproved', 'charter',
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


def pin_stable(module_path: str) -> dict:
    src = Path(module_path).expanduser().resolve()
    if not src.is_file():
        return {'ok': False, 'error': 'not_found'}
    STABLE.mkdir(parents=True, exist_ok=True, mode=0o700)
    dest = STABLE / src.name
    shutil.copy2(src, dest)
    meta = {'module': src.name, 'source': str(src), 'pinned_at': now(), 'bytes': dest.stat().st_size}
    _write(STABLE / f'{src.name}.pin.json', meta)
    return {'ok': True, 'pin': meta}


def start_experiment(title: str, source_module: str, patch_note: str) -> dict:
    src = Path(source_module).expanduser().resolve()
    # safety: refuse if content looks like hard risk policy edit intent
    low = (patch_note or '').lower()
    if any(x.lower() in low for x in FORBIDDEN_TOUCH):
        return {'ok': False, 'error': 'forbidden_self_edit', 'note': '禁止改最高权限/审批/紧急停止'}
    pin = pin_stable(str(src))
    if not pin.get('ok'):
        return pin
    eid = 'SE-' + uuid.uuid4().hex[:10]
    exp_dir = EXPERIMENTS / eid
    exp_dir.mkdir(parents=True, exist_ok=True)
    copy = exp_dir / src.name
    shutil.copy2(src, copy)
    # safe optimization experiment: add comment-only annotation in copy
    text = copy.read_text(encoding='utf-8', errors='replace')
    copy.write_text(
        text + f'\n\n# TITAN_SELF_EXPERIMENT {eid}: {patch_note[:120]}\n',
        encoding='utf-8')
    run = {
        'schema': 'veltrix.titan.self/v1',
        'id': eid,
        'title': title,
        'source': str(src),
        'experiment_copy': str(copy),
        'stable_pin': pin.get('pin'),
        'status': 'experiment_ready',
        'promote_requires_review': True,
        'runtime_overwrite_forbidden': True,
        'created_at': now(),
    }
    _write(SELF / f'{eid}.json', run)
    return {'ok': True, 'run': run}


def rollback_experiment(experiment_id: str) -> dict:
    p = SELF / f'{experiment_id}.json'
    if not p.is_file():
        return {'ok': False, 'error': 'not_found'}
    run = json.loads(p.read_text(encoding='utf-8'))
    pin = run.get('stable_pin') or {}
    pinned = STABLE / Path(run.get('source', '')).name
    run['rollback'] = {
        'at': now(),
        'stable_available': pinned.is_file(),
        'note': '实验副本可删；稳定钉扎保留；未覆盖运行中服务',
    }
    run['status'] = 'rolled_back'
    _write(p, run)
    # delete experiment copy only
    exp_copy = Path(run.get('experiment_copy') or '')
    if exp_copy.is_file():
        exp_copy.unlink()
    return {'ok': True, 'run': run, 'stable_pin_exists': pinned.is_file()}
