#!/usr/bin/env python3
"""夜莺 N5 · Feature Registry + Anti-Duplication 门禁。"""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
REG = ROOT / 'aos' / 'nexus' / 'features'

STATUSES = (
    'implemented', 'partial', 'broken', 'deprecated', 'planned', 'unverified',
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


def _reg_path(project_id: str) -> Path:
    return REG / f'{project_id}.json'


def load(project_id: str) -> dict:
    p = _reg_path(project_id)
    if p.is_file():
        return json.loads(p.read_text(encoding='utf-8'))
    return {
        'schema': 'veltrix.nexus.features/v1',
        'project_id': project_id,
        'features': {},
        'updated_at': None,
    }


def save(reg: dict) -> Path:
    reg['updated_at'] = now()
    return _write(_reg_path(reg['project_id']), reg)


def upsert(project_id: str, *, name: str, description: str,
           module: str | None = None, files: list | None = None,
           apis: list | None = None, status: str = 'planned',
           requirement_source: str | None = None, platforms: list | None = None,
           known_issues: list | None = None, tests: list | None = None,
           commits: list | None = None, feature_id: str | None = None) -> dict:
    if status not in STATUSES:
        return {'ok': False, 'error': 'bad_status', 'allowed': list(STATUSES)}
    reg = load(project_id)
    fid = feature_id or ('F-' + uuid.uuid4().hex[:10])
    existing = reg['features'].get(fid, {})
    feat = {
        'id': fid,
        'name': name,
        'description': description,
        'requirement_source': requirement_source,
        'module': module,
        'files': files or existing.get('files') or [],
        'apis': apis or existing.get('apis') or [],
        'data_deps': existing.get('data_deps') or [],
        'platforms': platforms or existing.get('platforms') or ['macos'],
        'status': status,
        'known_issues': known_issues or existing.get('known_issues') or [],
        'tests': tests or existing.get('tests') or [],
        'commits': commits or existing.get('commits') or [],
        'history': (existing.get('history') or []) + [{'at': now(), 'status': status, 'name': name}],
        'updated_at': now(),
    }
    reg['features'][fid] = feat
    save(reg)
    try:
        from aos_nexus_state import emit
        emit('feature.updated', project_id=project_id, payload={'id': fid, 'status': status})
    except Exception:
        pass
    return {'ok': True, 'feature': feat}


def search(project_id: str, query: str, *, limit: int = 15) -> dict:
    reg = load(project_id)
    q = (query or '').lower().strip()
    tokens = [t for t in re.split(r'[\s/_-]+', q) if len(t) >= 2]
    # 中文：整段 + 2~4 字滑动窗口（避免只匹配整句）
    for run in re.findall(r'[\u4e00-\u9fff]+', q):
        if len(run) >= 2:
            tokens.append(run)
        for n in (2, 3, 4):
            for i in range(0, max(0, len(run) - n + 1)):
                tokens.append(run[i:i + n])
    tokens = list(dict.fromkeys(tokens))
    hits = []
    for fid, f in reg.get('features', {}).items():
        name = (f.get('name') or '').lower()
        blob = ' '.join([
            name, f.get('description') or '',
            f.get('module') or '', ' '.join(f.get('files') or []),
            ' '.join(f.get('apis') or []),
        ]).lower()
        score = 0
        if q and q in blob:
            score += 10
        if name and (name in q or q in name):
            score += 12
        for t in tokens:
            if t in blob:
                score += 2
        if score:
            hits.append({'score': score, 'feature': f})
    hits.sort(key=lambda x: -x['score'])
    return {'ok': True, 'n': len(hits[:limit]), 'hits': hits[:limit]}


def anti_duplication_gate(project_id: str, intent: str, *,
                          code_roots: list | None = None) -> dict:
    """需求理解 → 资产检索 → 代码粗检 → 决策。"""
    intent = (intent or '').strip()
    if len(intent) < 3:
        return {'ok': False, 'error': 'empty_intent'}
    assets = search(project_id, intent, limit=10)
    similar = [h for h in assets.get('hits', []) if h['score'] >= 4]
    code_hits = []
    for root in (code_roots or []):
        rp = Path(root)
        if not rp.is_dir():
            continue
        # 轻量文件名匹配（不跑全库 grep 以免过重）
        tokens = [t for t in re.split(r'[\s/_-]+', intent.lower()) if len(t) >= 3][:5]
        for t in tokens:
            for p in list(rp.rglob(f'*{t}*'))[:20]:
                if any(x in str(p) for x in ('.git', 'node_modules', '__pycache__', '.venv')):
                    continue
                code_hits.append(str(p)[:200])
                if len(code_hits) >= 15:
                    break
            if len(code_hits) >= 15:
                break
    decision = 'create'
    reason = 'no_similar_feature_found'
    if similar:
        top = similar[0]['feature']
        st = top.get('status')
        if st == 'implemented':
            decision = 'reuse'
            reason = f"feature_exists:{top.get('id')}:{top.get('name')}"
        elif st in ('partial', 'broken', 'unverified'):
            decision = 'repair_or_upgrade'
            reason = f"feature_partial:{top.get('id')}:{top.get('name')}"
        elif st == 'planned':
            decision = 'continue_planned'
            reason = f"feature_planned:{top.get('id')}"
        else:
            decision = 'review_existing'
            reason = f"feature_status:{st}:{top.get('id')}"
    elif code_hits:
        decision = 'inspect_code_first'
        reason = 'filename_similarity_without_registry'

    result = {
        'ok': True,
        'intent': intent,
        'project_id': project_id,
        'decision': decision,
        'reason': reason,
        'similar_features': similar[:5],
        'code_hints': code_hits[:10],
        'gate': 'pass' if decision != 'create' or not similar else 'block_duplicate',
        'allow_create': decision == 'create',
        'note': '确需重做须说明原因、迁移、兼容与验收；口头承诺不算门禁',
    }
    # 记录到经验层
    try:
        from aos_nexus_memory import put
        put('experience', {'kind': 'anti_dupe', **{k: result[k] for k in (
            'intent', 'decision', 'reason', 'allow_create')}},
            project_id=project_id, source='ai_suggestion', agent='system',
            tags=['anti_dupe', 'nexus'])
    except Exception:
        pass
    return result


def seed_veltrix_features() -> dict:
    """登记现有 VELTRIX/AOS 关键资产，防夜莺重复建设。"""
    pid = 'veltrix-aos'
    seeds = [
        ('Goal Engine', '自然语言目标分解执行', 'aos_goal.py', 'implemented'),
        ('Telegram Bot', '远程指挥与审批', 'aos_telegram.py', 'implemented'),
        ('AI Hub', '多模型适配器调度', 'ai_hub', 'implemented'),
        ('Project Registry', '多项目注册与优先级', 'aos_projects.py', 'implemented'),
        ('Experience Store', '成功/失败经验指纹', 'aos_experience.py', 'implemented'),
        ('Media Director', '内容准备与发布', 'aos_media.py', 'implemented'),
        ('X Publisher', 'X/Twitter 发帖', 'aos_x.py', 'implemented'),
        ('R&D Loop', '隔离研发与合并审批', 'aos_rd.py', 'implemented'),
        ('Command Center', '技术总览面板', 'aos_command_center.py', 'partial'),
        ('Nexus Agent Bus', '三 AI 持久消息', 'aos_nexus_bus.py', 'planned'),
        ('Nexus Shared Memory', '六层共享记忆', 'aos_nexus_memory.py', 'planned'),
        ('Nexus Handoff', '标准化六向交接', 'aos_nexus_handoff.py', 'planned'),
        ('Feature Registry', '功能资产与防重复', 'aos_nexus_features.py', 'planned'),
    ]
    ids = []
    for name, desc, mod, st in seeds:
        r = upsert(pid, name=name, description=desc, module=mod,
                   files=[mod], status=st, requirement_source='夜莺/夜行继承')
        if r.get('ok'):
            ids.append(r['feature']['id'])
    return {'ok': True, 'project_id': pid, 'seeded': len(ids)}
