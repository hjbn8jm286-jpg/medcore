#!/usr/bin/env python3
"""TITAN T3 · 动态逻辑研发团队（角色≠新购 AI）。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
TEAMS = ROOT / 'aos' / 'titan' / 'teams'

ROLES = (
    '项目负责人', '产品分析师', '首席架构师', '核心开发工程师',
    '前端开发工程师', '后端开发工程师', '数据工程师', '跨平台工程师',
    '测试工程师', '安全审查员', '发布工程师', '技术文档工程师',
)

AGENTS = ('cursor', 'codex', 'deepseek')

# 默认能力偏好（可被负载覆盖）
ROLE_PREFER = {
    '项目负责人': 'cursor',
    '产品分析师': 'deepseek',
    '首席架构师': 'codex',
    '核心开发工程师': 'cursor',
    '前端开发工程师': 'cursor',
    '后端开发工程师': 'codex',
    '数据工程师': 'deepseek',
    '跨平台工程师': 'cursor',
    '测试工程师': 'deepseek',
    '安全审查员': 'deepseek',
    '发布工程师': 'codex',
    '技术文档工程师': 'deepseek',
}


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


def _load_bus_pending() -> dict:
    pending = {a: 0 for a in AGENTS}
    try:
        from aos_nexus_bus import offline_pending
        for a in AGENTS:
            pending[a] = int(offline_pending(a).get('pending') or 0)
    except Exception:
        pass
    return pending


def assign_roles(needed: list[str], *, phase: str = 'general') -> dict:
    pending = _load_bus_pending()
    # 负载低者优先；同负载用偏好
    assignment = {}
    load = dict(pending)
    for role in needed:
        if role not in ROLES:
            continue
        prefer = ROLE_PREFER.get(role, 'cursor')
        candidates = sorted(AGENTS, key=lambda a: (load[a], 0 if a == prefer else 1))
        pick = candidates[0]
        assignment[role] = pick
        load[pick] += 1
    return {
        'phase': phase,
        'assignment': assignment,
        'load_after': load,
        'pending_before': pending,
        'note': '逻辑角色；实现与验收角色应尽量分离',
    }


def form_team(project_id: str, *, phase: str = 'build',
              extra_roles: list | None = None) -> dict:
    base = {
        'define': ['项目负责人', '产品分析师', '首席架构师', '技术文档工程师'],
        'build': ['项目负责人', '首席架构师', '核心开发工程师', '后端开发工程师',
                  '前端开发工程师', '测试工程师'],
        'migrate': ['项目负责人', '首席架构师', '数据工程师', '核心开发工程师',
                    '测试工程师', '安全审查员'],
        'siege': ['项目负责人', '首席架构师', '核心开发工程师', '测试工程师', '安全审查员'],
        'release': ['项目负责人', '测试工程师', '发布工程师', '技术文档工程师', '安全审查员'],
    }
    needed = list(base.get(phase, base['build']))
    for r in (extra_roles or []):
        if r not in needed:
            needed.append(r)
    asg = assign_roles(needed, phase=phase)
    # 强制：若同一 agent 既是核心开发又是测试，把测试转给另一 agent
    impl = asg['assignment'].get('核心开发工程师')
    test = asg['assignment'].get('测试工程师')
    if impl and test and impl == test:
        for a in AGENTS:
            if a != impl:
                asg['assignment']['测试工程师'] = a
                break
    tid = 'TM-' + uuid.uuid4().hex[:10]
    team = {
        'schema': 'veltrix.titan.team/v1',
        'id': tid,
        'project_id': project_id,
        'phase': phase,
        'roles': asg['assignment'],
        'separation': {
            'implementer': asg['assignment'].get('核心开发工程师'),
            'acceptor': asg['assignment'].get('测试工程师'),
        },
        'at': now(),
    }
    _write(TEAMS / f'{tid}.json', team)
    try:
        from aos_nexus_bus import send
        for role, agent in team['roles'].items():
            send('system', agent, 'task',
                 f'TITAN team {tid}: you are {role} for {project_id} phase={phase}',
                 project_id=project_id, priority='normal',
                 dedupe_key=f'titan-team:{tid}:{agent}:{role}')
    except Exception:
        pass
    return {'ok': True, 'team': team}
