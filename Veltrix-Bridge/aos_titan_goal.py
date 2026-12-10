#!/usr/bin/env python3
"""TITAN T1 · Complex Goal Engine — 战略目标层级 + DAG + 跨会话持久化。

复用 aos_goal / Nexus state；不替代现有简单目标路径。
"""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
ENG = ROOT / 'aos' / 'titan' / 'engines'
LEVELS = (
    'strategy', 'project', 'milestone', 'subsystem',
    'module', 'task', 'step', 'evidence',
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


def _path(eid: str) -> Path:
    return ENG / f'{eid}.json'


def load(eid: str) -> dict | None:
    p = _path(eid)
    if not p.is_file():
        return None
    return json.loads(p.read_text(encoding='utf-8'))


def list_engines(*, limit: int = 30) -> list:
    if not ENG.is_dir():
        return []
    rows = []
    for p in sorted(ENG.glob('*.json'), key=lambda x: x.stat().st_mtime, reverse=True)[:limit]:
        try:
            rows.append(json.loads(p.read_text(encoding='utf-8')))
        except (OSError, ValueError):
            continue
    return rows


def _node(level: str, title: str, *, deps: list | None = None, parallel_ok: bool = False,
          owner_role: str | None = None, acceptance: list | None = None) -> dict:
    return {
        'id': uuid.uuid4().hex[:12],
        'level': level,
        'title': title,
        'status': 'open',  # open|ready|running|blocked|done|failed
        'deps': deps or [],
        'parallel_ok': parallel_ok,
        'owner_role': owner_role,
        'acceptance': acceptance or [],
        'evidence': [],
        'children': [],
        'updated_at': now(),
    }


def classify_complexity(objective: str) -> dict:
    t = (objective or '').strip()
    score = 0
    reasons = []
    patterns = [
        (r'完整|从零|平台|大型|重构|迁移|架构|跨平台|数据库|联合|长期', 3, 'strategic_keywords'),
        (r'开发一个|网站|后端|桌面|应用', 2, 'product_build'),
        (r'彻底|重新设计|差异|升级.*核心', 3, 'hard_transform'),
        (r'修复|检查|查询|状态', 0, 'simple_ops'),
    ]
    for rx, w, tag in patterns:
        if re.search(rx, t, re.I):
            score += w
            reasons.append(tag)
    kind = 'simple'
    if score >= 6:
        kind = 'titan_strategy'
    elif score >= 3:
        kind = 'titan_project'
    return {'kind': kind, 'score': score, 'reasons': reasons, 'objective': t}


def plan_strategy(objective: str, *, project_id: str | None = None) -> dict:
    """将大型目标展开为层级计划（可跨会话持久）。"""
    cls = classify_complexity(objective)
    eid = 'TE-' + uuid.uuid4().hex[:10]
    pid = project_id or ('titan-' + uuid.uuid4().hex[:8])

    # 通用里程碑骨架（按目标类型微调）
    milestones = [
        ('需求与边界', ['产品目标澄清', '范围边界', '验收标准草案']),
        ('架构与技术选型', ['现状/调研', '架构方案', '技术栈决策记录']),
        ('工程落地', ['工程结构', '核心模块', '辅助模块']),
        ('验证与交付', ['测试', '文档', '可运行交付物']),
    ]
    if re.search(r'迁移|重构|架构', objective):
        milestones = [
            ('现状审计与功能基线', ['功能资产登记', '依赖分析', '回归基线']),
            ('架构方案与风险', ['候选方案', '风险评估', '迁移路径']),
            ('隔离实验与分阶段迁移', ['实验分支', '兼容验证', '回滚预案']),
            ('独立验收与授权合并', ['对照验收', '用户审批点', '合并准备']),
        ]
    if re.search(r'从零|完整|平台|软件|网站|应用', objective):
        milestones = [
            ('产品定义', ['目标理解', '用户需求', '产品边界', 'PRD草案']),
            ('架构设计', ['系统架构', '数据模型', '接口协议', 'UI草图']),
            ('研发实现', ['工程脚手架', '核心功能', '辅助模块']),
            ('质量与发布准备', ['单测', '集成测', '文档', '安装/运行说明']),
        ]

    root = _node('strategy', objective[:200], acceptance=['阶段性可验证成果', '真实证据', '无虚构进度'])
    proj = _node('project', f'工程：{objective[:80]}', owner_role='项目负责人',
                 acceptance=['持久化档案', '里程碑可追踪'])
    root['children'].append(proj['id'])

    nodes = {root['id']: root, proj['id']: proj}
    prev_ms = None
    for ms_title, modules in milestones:
        ms = _node('milestone', ms_title, deps=[prev_ms] if prev_ms else [proj['id']],
                   owner_role='项目负责人', acceptance=[f'{ms_title}完成并有证据'])
        if prev_ms:
            # milestone depends on previous milestone node id
            ms['deps'] = [prev_ms]
        else:
            ms['deps'] = []
        proj['children'].append(ms['id'])
        nodes[ms['id']] = ms
        for i, mod in enumerate(modules):
            mod_n = _node('module', mod, deps=[ms['id']], parallel_ok=(i > 0),
                          owner_role='核心开发工程师',
                          acceptance=[f'{mod}可检查产物'])
            task = _node('task', f'执行：{mod}', deps=[mod_n['id']],
                         owner_role='核心开发工程师')
            step = _node('step', f'产出证据：{mod}', deps=[task['id']],
                         owner_role='测试工程师')
            mod_n['children'] = [task['id']]
            task['children'] = [step['id']]
            ms['children'].append(mod_n['id'])
            nodes[mod_n['id']] = mod_n
            nodes[task['id']] = task
            nodes[step['id']] = step
        prev_ms = ms['id']

    engine = {
        'schema': 'veltrix.titan.engine/v1',
        'id': eid,
        'project_id': pid,
        'objective': objective,
        'complexity': cls,
        'root_id': root['id'],
        'nodes': nodes,
        'budget': {
            'time_hours': 40,
            'ai_calls': 200,
            'retries_per_task': 3,
            'concurrency': 2,
        },
        'critical_path': _critical_path(nodes, root['id']),
        'parallel_ready': [],
        'status': 'planned',
        'checkpoints': [],
        'created_at': now(),
        'updated_at': now(),
    }
    engine['parallel_ready'] = ready_tasks(engine)
    _write(_path(eid), engine)
    try:
        from aos_nexus_memory import put
        put('project_long', {'titan_engine': eid, 'objective': objective[:300]},
            project_id=pid, source='ai_suggestion', agent='system', tags=['titan', 'plan'])
        from aos_nexus_state import update, emit
        update(pid, {
            'tasks_open': [objective[:80]],
            'owner': 'titan',
            'features_wip': ['titan-engine'],
        }, agent='titan')
        emit('task.started', project_id=pid, agent='titan',
             payload={'engine': eid, 'kind': cls['kind']})
    except Exception:
        pass
    return {'ok': True, 'engine': engine}


def _critical_path(nodes: dict, root_id: str) -> list:
    """简单最长依赖链（按 milestone 顺序）。"""
    path = []
    # collect milestones in dep order
    milestones = [n for n in nodes.values() if n.get('level') == 'milestone']
    # topo-ish by deps length
    milestones.sort(key=lambda n: len(n.get('deps') or []))
    for m in milestones:
        path.append(m['id'])
    return path


def ready_tasks(engine: dict) -> list:
    nodes = engine.get('nodes') or {}
    done = {nid for nid, n in nodes.items() if n.get('status') == 'done'}
    ready = []
    for nid, n in nodes.items():
        if n.get('level') not in ('task', 'module', 'step'):
            continue
        if n.get('status') not in ('open', 'ready'):
            continue
        deps = n.get('deps') or []
        if all((d in done) or (nodes.get(d, {}).get('status') == 'done') or
               (nodes.get(d, {}).get('level') in ('milestone', 'project', 'strategy') and
                nodes.get(d, {}).get('status') in ('open', 'ready', 'running', 'done'))
               for d in deps):
            # milestone gates: previous milestone must be done for later modules
            if n.get('level') == 'module':
                # find parent milestone via reverse children scan
                parent_ms = None
                for m in nodes.values():
                    if m.get('level') == 'milestone' and nid in (m.get('children') or []):
                        parent_ms = m
                        break
                if parent_ms:
                    prev = (parent_ms.get('deps') or [None])[0]
                    if prev and nodes.get(prev, {}).get('status') != 'done':
                        # allow first milestone modules
                        if nodes.get(prev, {}).get('level') == 'milestone':
                            continue
            ready.append({'id': nid, 'title': n.get('title'), 'level': n.get('level'),
                          'role': n.get('owner_role')})
    return ready[:40]


def mark_done(engine_id: str, node_id: str, *, evidence: str | None = None,
              agent: str = 'system') -> dict:
    eng = load(engine_id)
    if not eng:
        return {'ok': False, 'error': 'engine_not_found'}
    node = (eng.get('nodes') or {}).get(node_id)
    if not node:
        return {'ok': False, 'error': 'node_not_found'}
    node['status'] = 'done'
    node['updated_at'] = now()
    if evidence:
        node.setdefault('evidence', []).append({'at': now(), 'by': agent, 'text': evidence[:500]})
    # auto-complete parents if all children done
    for n in eng['nodes'].values():
        ch = n.get('children') or []
        if ch and all(eng['nodes'].get(c, {}).get('status') == 'done' for c in ch):
            if n.get('status') != 'done':
                n['status'] = 'done'
                n['updated_at'] = now()
    eng['parallel_ready'] = ready_tasks(eng)
    eng['updated_at'] = now()
    # progress by accepted milestones/tasks — no fake %
    total_ms = [n for n in eng['nodes'].values() if n['level'] == 'milestone']
    done_ms = [n for n in total_ms if n['status'] == 'done']
    eng['progress'] = {
        'milestones_done': len(done_ms),
        'milestones_total': len(total_ms),
        'tasks_done': sum(1 for n in eng['nodes'].values() if n['level'] == 'task' and n['status'] == 'done'),
        'tasks_total': sum(1 for n in eng['nodes'].values() if n['level'] == 'task'),
        'note': '进度仅按已验收里程碑/任务计数，不用虚构百分比',
    }
    if len(done_ms) == len(total_ms) and total_ms:
        eng['status'] = 'completed'
    else:
        eng['status'] = 'running'
    _write(_path(engine_id), eng)
    return {'ok': True, 'engine': eng, 'node': node}


def checkpoint(engine_id: str, note: str = '') -> dict:
    eng = load(engine_id)
    if not eng:
        return {'ok': False, 'error': 'engine_not_found'}
    cp = {
        'id': uuid.uuid4().hex[:10],
        'at': now(),
        'note': note,
        'progress': eng.get('progress'),
        'status': eng.get('status'),
        'ready': eng.get('parallel_ready'),
    }
    eng.setdefault('checkpoints', []).append(cp)
    eng['updated_at'] = now()
    _write(_path(engine_id), eng)
    cp_path = ENG / 'checkpoints' / f'{engine_id}_{cp["id"]}.json'
    _write(cp_path, {'engine_id': engine_id, **cp, 'snapshot_status': eng.get('status')})
    return {'ok': True, 'checkpoint': cp, 'path': str(cp_path)}


def resume(engine_id: str) -> dict:
    eng = load(engine_id)
    if not eng:
        return {'ok': False, 'error': 'engine_not_found'}
    ready = ready_tasks(eng)
    eng['parallel_ready'] = ready
    eng['status'] = 'running' if eng.get('status') != 'completed' else 'completed'
    eng['updated_at'] = now()
    _write(_path(engine_id), eng)
    return {'ok': True, 'engine_id': engine_id, 'ready': ready, 'progress': eng.get('progress'),
            'objective': eng.get('objective')}
