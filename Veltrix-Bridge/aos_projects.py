#!/usr/bin/env python3
"""夜行 E6 · 统一项目注册中心。

每项目：目标、队列视图、权限范围、记忆空间、资源预算、验收标准、优先级。
中央协调：按优先级分配并发席位（受 resources.gate 约束）。
Telegram：/project <id> … 或目标前缀 @medcore / project:veltrix
"""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
REG = ROOT / 'aos' / 'projects' / 'registry.json'
ACTIVE = ROOT / 'aos' / 'projects' / 'active.json'
MEM = ROOT / 'aos' / 'projects' / 'memory'

SEED = {
    'medcore': {
        'name': 'MedCore',
        'priority': 100,
        'domains_allow': ['medcore', 'infra', 'dev'],
        'permissions': {'daily_medcore': False, 'isolated_qa': True, 'publish': False},
        'budget': {'max_parallel_goals': 3, 'max_ai_per_cycle': 3},
        'acceptance': ['不打开日常 MedCore', '隔离 QA 可验证'],
        'memory_ns': 'project/medcore',
        'aliases': ['medcore', '题库', '教材', 'MedCore', 'm e d c o r e'],
    },
    'veltrix': {
        'name': 'VELTRIX AOS',
        'priority': 90,
        'domains_allow': ['infra', 'dev', 'general'],
        'permissions': {'self_evolve_sandbox': True, 'edit_hard_risk': False},
        'budget': {'max_parallel_goals': 5, 'max_ai_per_cycle': 4},
        'acceptance': ['不破坏已有功能', '证据优先'],
        'memory_ns': 'project/veltrix',
        'aliases': [
            'veltrix', 'aos', '夜行', 'omniverse', 'omnivers', 'OMNIVERSE',
            'liberty', 'vitalis', 'paradox', 'matrix', 'veltrix-aos',
        ],
    },
    'software': {
        'name': '其他软件研发',
        'priority': 70,
        'domains_allow': ['dev', 'infra', 'general'],
        'permissions': {'repo_write': True},
        'budget': {'max_parallel_goals': 3, 'max_ai_per_cycle': 2},
        'acceptance': ['编译/测试可验证'],
        'memory_ns': 'project/software',
        'aliases': ['软件', '研发', 'software'],
    },
    'knowledge': {
        'name': '学习与知识管理',
        'priority': 50,
        'domains_allow': ['general', 'dev'],
        'permissions': {'notion': True},
        'budget': {'max_parallel_goals': 2, 'max_ai_per_cycle': 1},
        'acceptance': ['知识条目可检索'],
        'memory_ns': 'project/knowledge',
        'aliases': ['学习', '知识', 'knowledge'],
    },
    'brand': {
        'name': '品牌运营',
        'priority': 40,
        'domains_allow': ['general', 'medcore'],
        'permissions': {'public_publish': False, 'draft_ok': True},
        'budget': {'max_parallel_goals': 2, 'max_ai_per_cycle': 1},
        'acceptance': ['素材仅内部；公开发布需审批'],
        'memory_ns': 'project/brand',
        'aliases': ['品牌', '运营', 'brand', 'media'],
    },
    'webops': {
        'name': '网站与服务器',
        'priority': 60,
        'domains_allow': ['infra', 'dev'],
        'permissions': {'prod_change': False},
        'budget': {'max_parallel_goals': 2, 'max_ai_per_cycle': 2},
        'acceptance': ['生产变更需审批'],
        'memory_ns': 'project/webops',
        'aliases': ['网站', '服务器', 'web', '官网'],
    },
    'assets': {
        'name': '数字资产与自动化工作流',
        'priority': 55,
        'domains_allow': ['infra', 'dev', 'general'],
        'permissions': {'workflow_auto': True},
        'budget': {'max_parallel_goals': 2, 'max_ai_per_cycle': 2},
        'acceptance': ['工作流须 tested 才 auto'],
        'memory_ns': 'project/assets',
        'aliases': ['资产', '工作流', 'automation'],
    },
}


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)


def load_registry() -> dict:
    if REG.is_file():
        try:
            return json.loads(REG.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    doc = {'schema': 'veltrix.aos.projects/v1', 'projects': {}, 'updated_at': None}
    for pid, meta in SEED.items():
        doc['projects'][pid] = {
            'id': pid,
            **meta,
            'created_at': now(),
            'goals_queue': [],
            'stats': {'submitted': 0, 'completed': 0, 'failed': 0},
        }
        (MEM / pid).mkdir(parents=True, exist_ok=True, mode=0o700)
    doc['updated_at'] = now()
    _write(REG, doc)
    return doc


def save_registry(doc: dict) -> None:
    doc['updated_at'] = now()
    _write(REG, doc)


def ensure_seed() -> dict:
    doc = load_registry()
    changed = False
    for pid, meta in SEED.items():
        if pid not in doc['projects']:
            doc['projects'][pid] = {
                'id': pid, **meta, 'created_at': now(),
                'goals_queue': [], 'stats': {'submitted': 0, 'completed': 0, 'failed': 0},
            }
            (MEM / pid).mkdir(parents=True, exist_ok=True, mode=0o700)
            changed = True
            continue
        # 合并别名与内部席位上限（只升不降服务商/真钱；仅并行 Goal 席位）
        proj = doc['projects'][pid]
        seed_aliases = list(meta.get('aliases') or [])
        cur_aliases = list(proj.get('aliases') or [])
        for a in seed_aliases:
            if a not in cur_aliases:
                cur_aliases.append(a)
                changed = True
        proj['aliases'] = cur_aliases
        seed_bud = dict(meta.get('budget') or {})
        cur_bud = dict(proj.get('budget') or {})
        for k, v in seed_bud.items():
            try:
                if int(cur_bud.get(k) or 0) < int(v):
                    cur_bud[k] = v
                    changed = True
            except (TypeError, ValueError):
                cur_bud[k] = v
                changed = True
        proj['budget'] = cur_bud
    if changed:
        save_registry(doc)
    return doc


def get_project(pid: str) -> dict | None:
    doc = ensure_seed()
    return doc['projects'].get(pid)


def list_projects() -> list[dict]:
    doc = ensure_seed()
    rows = []
    for pid, p in doc['projects'].items():
        rows.append({
            'id': pid,
            'name': p.get('name'),
            'priority': p.get('priority'),
            'budget': p.get('budget'),
            'stats': p.get('stats'),
            'queue_len': len(p.get('goals_queue') or []),
        })
    rows.sort(key=lambda r: (-int(r.get('priority') or 0), r['id']))
    return rows


def resolve_project(text: str, explicit: str | None = None) -> dict:
    """从显式 id 或文本前缀/别名解析项目。"""
    ensure_seed()
    if explicit and get_project(explicit):
        return {'project_id': explicit, 'project': get_project(explicit), 'source': 'explicit'}
    t = (text or '').strip()
    # @medcore / project:veltrix / 【品牌】
    m = re.match(r'^@([\w\-]+)\s+(.*)$', t, re.I)
    if m and get_project(m.group(1).lower()):
        return {'project_id': m.group(1).lower(), 'project': get_project(m.group(1).lower()),
                'objective': m.group(2).strip(), 'source': 'at_prefix'}
    m = re.match(r'^project:([\w\-]+)\s+(.*)$', t, re.I)
    if m and get_project(m.group(1).lower()):
        return {'project_id': m.group(1).lower(), 'project': get_project(m.group(1).lower()),
                'objective': m.group(2).strip(), 'source': 'project_prefix'}
    # alias scan
    low = t.lower()
    doc = load_registry()
    for pid, p in doc['projects'].items():
        for al in p.get('aliases') or []:
            if al.lower() in low:
                return {'project_id': pid, 'project': p, 'objective': t, 'source': 'alias:' + al}
    # default veltrix
    return {'project_id': 'veltrix', 'project': get_project('veltrix'), 'objective': t, 'source': 'default'}


def memory_path(pid: str) -> Path:
    path = MEM / pid
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    return path


def append_memory(pid: str, kind: str, text: str, meta: dict | None = None) -> Path:
    path = memory_path(pid) / 'log.jsonl'
    row = {'at': now(), 'kind': kind, 'text': text[:500], 'meta': meta or {}}
    with path.open('a', encoding='utf-8') as f:
        f.write(json.dumps(row, ensure_ascii=False) + '\n')
    return path


def allocate_slots(gate: dict | None = None) -> dict:
    """按项目优先级分配并发目标席位（中央指挥官）。

    高优先级项目优先吃满自身 cap，再向下分配——避免均摊后主项目只剩 1 席。
    单位：parallel_goal_slots（内部），受 gate.allow_new_tasks / 硬件压力约束。
    """
    if gate is None:
        try:
            import resources
            gate = resources.gate()
        except Exception:  # noqa: BLE001
            gate = {'parallelism': 1, 'allow_new_tasks': True}
    if not gate.get('allow_new_tasks', True):
        return {'total': 0, 'by_project': {}, 'note': 'gate_blocked'}
    total = max(1, min(10, int(gate.get('parallelism') or 1) * 3))
    projects = list_projects()  # 已按 priority 降序
    by = {p['id']: 0 for p in projects}
    remaining = total
    # 严格优先级：先把高优先级吃到 cap，再分给下一档（禁止均摊）
    for p in projects:
        if remaining <= 0:
            break
        cap = int(((p.get('budget') or {}).get('max_parallel_goals') or 1))
        take = min(cap, remaining)
        by[p['id']] = take
        remaining -= take
    return {
        'total': total,
        'by_project': by,
        'gate_parallelism': gate.get('parallelism'),
        'unallocated': remaining,
        'unit': 'parallel_goal_slots',
    }


def can_accept_goal(pid: str, gate: dict | None = None) -> dict:
    """席位检查。注意：这是内部并行 Goal 席位，不是服务商额度/真钱。"""
    # 受理前先尝试释放僵尸占用（失败不阻塞）
    try:
        from aos_budget_director import reconcile_stale_slots
        reconcile_stale_slots(max_age_hours=6.0)
    except Exception:  # noqa: BLE001
        pass
    alloc = allocate_slots(gate)
    slots = int((alloc.get('by_project') or {}).get(pid) or 0)
    doc = load_registry()
    proj = doc['projects'].get(pid) or {}
    active = len([g for g in (proj.get('goals_queue') or []) if g.get('state') == 'running'])
    ok = slots > 0 and active < slots and alloc.get('total', 0) > 0
    reason = None
    if not ok:
        if not gate or not (gate or {}).get('allow_new_tasks', True):
            # gate 可能未传入；再读一次
            if alloc.get('total', 0) <= 0:
                reason = 'gate_or_hardware_blocked'
            else:
                reason = 'parallel_slots_full'
        else:
            reason = 'parallel_slots_full'
    return {
        'ok': ok, 'slots': slots, 'active': active, 'alloc': alloc,
        'remaining': max(0, slots - active),
        'limit_type': 'project_parallel_slots',
        'unit': 'parallel_goal_slots',
        'reason': reason,
        # 兼容旧字段名（不得再当「真预算」解释）
        'legacy_reason': None if ok else 'project_budget_or_gate',
    }


def register_goal(pid: str, goal_id: str, objective: str, state: str = 'running') -> None:
    doc = load_registry()
    proj = doc['projects'].get(pid)
    if not proj:
        return
    q = proj.setdefault('goals_queue', [])
    # 防重复扣席：同一 goal_id 不二次登记
    for g in q:
        if g.get('goal_id') == goal_id:
            g['state'] = state
            g['objective'] = (objective or g.get('objective') or '')[:160]
            save_registry(doc)
            return
    q.append({'goal_id': goal_id, 'objective': objective[:160], 'state': state, 'at': now()})
    proj['goals_queue'] = q[-50:]
    stats = proj.setdefault('stats', {'submitted': 0, 'completed': 0, 'failed': 0})
    stats['submitted'] = stats.get('submitted', 0) + 1
    save_registry(doc)
    append_memory(pid, 'goal_submit', objective[:200], {'goal_id': goal_id})


def finish_goal(pid: str, goal_id: str, ok: bool) -> None:
    doc = load_registry()
    proj = doc['projects'].get(pid)
    if not proj:
        return
    touched = False
    for g in proj.get('goals_queue') or []:
        if g.get('goal_id') == goal_id and g.get('state') == 'running':
            g['state'] = 'completed' if ok else 'failed'
            g['finished_at'] = now()
            touched = True
        elif g.get('goal_id') == goal_id and g.get('state') not in ('completed', 'failed'):
            g['state'] = 'completed' if ok else 'failed'
            g['finished_at'] = now()
            touched = True
    if touched:
        stats = proj.setdefault('stats', {'submitted': 0, 'completed': 0, 'failed': 0})
        stats['completed' if ok else 'failed'] = stats.get('completed' if ok else 'failed', 0) + 1
        save_registry(doc)
        append_memory(pid, 'goal_done', goal_id, {'ok': ok})
        try:
            from aos_budget_director import resume_wait_queue
            resume_wait_queue(max_n=2)
        except Exception:  # noqa: BLE001
            pass


def check_permissions(pid: str, domains: list[str], objective: str = '') -> dict:
    proj = get_project(pid)
    if not proj:
        return {'ok': False, 'error': 'unknown_project'}
    allow = set(proj.get('domains_allow') or [])
    bad = [d for d in domains if d not in allow and d != 'general']
    perms = proj.get('permissions') or {}
    if re.search(r'日常\s*MedCore|/Applications/MedCore', objective or '', re.I):
        if not perms.get('daily_medcore'):
            return {'ok': False, 'error': 'project_forbids_daily_medcore'}
    if bad and 'general' not in allow:
        # soft: allow if any domain permitted
        if not any(d in allow for d in domains):
            return {'ok': False, 'error': 'domain_not_allowed', 'bad': bad}
    return {'ok': True, 'project': pid, 'permissions': perms}


def strip_project_prefix(text: str) -> tuple[str | None, str]:
    r = resolve_project(text)
    if r.get('source') in ('at_prefix', 'project_prefix') and r.get('objective') is not None:
        return r['project_id'], r['objective']
    return r.get('project_id'), text


if __name__ == '__main__':
    ensure_seed()
    print(json.dumps({
        'projects': list_projects(),
        'alloc': allocate_slots(),
    }, ensure_ascii=False, indent=2))
