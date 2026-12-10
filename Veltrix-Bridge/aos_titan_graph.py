#!/usr/bin/env python3
"""TITAN T6 · Engineering Graph — 需求/功能/文件/测试/提交关联。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
GRAPH = ROOT / 'aos' / 'titan' / 'graph'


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


def _gpath(project_id: str) -> Path:
    return GRAPH / f'{project_id}.json'


def load(project_id: str) -> dict:
    p = _gpath(project_id)
    if p.is_file():
        return json.loads(p.read_text(encoding='utf-8'))
    return {
        'schema': 'veltrix.titan.graph/v1',
        'project_id': project_id,
        'nodes': {},
        'edges': [],
        'updated_at': None,
    }


def add_node(project_id: str, kind: str, name: str, *, meta: dict | None = None,
             node_id: str | None = None) -> dict:
    g = load(project_id)
    nid = node_id or (kind[:3] + '-' + uuid.uuid4().hex[:8])
    g['nodes'][nid] = {'id': nid, 'kind': kind, 'name': name, 'meta': meta or {}, 'at': now()}
    g['updated_at'] = now()
    _write(_gpath(project_id), g)
    return {'ok': True, 'node': g['nodes'][nid]}


def link(project_id: str, src: str, dst: str, rel: str) -> dict:
    g = load(project_id)
    if src not in g['nodes'] or dst not in g['nodes']:
        return {'ok': False, 'error': 'missing_node'}
    edge = {'src': src, 'dst': dst, 'rel': rel, 'at': now()}
    g['edges'].append(edge)
    g['updated_at'] = now()
    _write(_gpath(project_id), g)
    return {'ok': True, 'edge': edge}


def impact(project_id: str, node_id: str, *, depth: int = 2) -> dict:
    """修改某节点时可能波及的关联（沿边 BFS）。"""
    g = load(project_id)
    if node_id not in g['nodes']:
        return {'ok': False, 'error': 'not_found'}
    seen = {node_id}
    frontier = [node_id]
    impacted = []
    for _ in range(max(1, depth)):
        nxt = []
        for cur in frontier:
            for e in g['edges']:
                other = None
                if e['src'] == cur:
                    other = e['dst']
                elif e['dst'] == cur:
                    other = e['src']
                if other and other not in seen:
                    seen.add(other)
                    nxt.append(other)
                    impacted.append({'id': other, 'node': g['nodes'].get(other), 'via': e['rel']})
        frontier = nxt
    return {'ok': True, 'from': node_id, 'impacted': impacted, 'n': len(impacted)}


def build_from_features(project_id: str) -> dict:
    """从 Feature Registry + 可选 arch 报告构建初始图谱。"""
    g = load(project_id)
    try:
        from aos_nexus_features import load as load_feat
        reg = load_feat(project_id)
        for fid, f in (reg.get('features') or {}).items():
            add_node(project_id, 'feature', f.get('name') or fid, meta=f, node_id=fid)
            for path in (f.get('files') or [])[:20]:
                file_id = 'file-' + path.replace('/', '_')[:40]
                add_node(project_id, 'file', path, node_id=file_id)
                link(project_id, fid, file_id, 'implements')
            for t in (f.get('tests') or [])[:10]:
                tid = 'test-' + str(t).replace('/', '_')[:40]
                add_node(project_id, 'test', str(t), node_id=tid)
                link(project_id, fid, tid, 'verified_by')
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200]}
    g = load(project_id)
    return {'ok': True, 'nodes': len(g['nodes']), 'edges': len(g['edges']), 'project_id': project_id}
