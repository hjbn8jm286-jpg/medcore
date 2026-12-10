#!/usr/bin/env python3
"""VELTRIX LIBERTY · 三 AI 自主发现 / 协作 / 探索（受 F 级与 HARD_RISK 约束）。

不新建孤立任务系统：复用 SENTINEL pool、Nexus bus、features 防重复、Goal Engine。
"""
from __future__ import annotations

import json
import hashlib
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
EXPLORE = ROOT / 'aos' / 'liberty' / 'explore'
RECEIPTS = ROOT / 'aos' / 'receipts' / 'liberty'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(path)
    return path


def preflight(project_id: str = 'veltrix-aos', *, topic: str = '') -> dict:
    """自主任务前强制检查：状态 / 队列 / 功能资产 / 防重复。"""
    checks = {}
    try:
        from aos_nexus_state import get
        st = get(project_id) or {}
        checks['state'] = {
            'active': len(st.get('tasks_active') or []),
            'open': len(st.get('tasks_open') or []),
            'branch': st.get('branch'),
            'version': st.get('version'),
        }
    except Exception as e:
        checks['state_error'] = str(e)[:120]
    try:
        from aos_nexus_bus import offline_pending
        checks['bus_pending'] = {
            a: offline_pending(a).get('pending', 0) for a in ('cursor', 'codex', 'deepseek')
        }
    except Exception as e:
        checks['bus_error'] = str(e)[:120]
    try:
        from aos_nexus_features import load, anti_duplication_gate
        reg = load(project_id)
        checks['features_n'] = len(reg.get('features') or {})
        if topic:
            checks['dupe_gate'] = anti_duplication_gate(project_id, topic)
    except Exception as e:
        checks['features_error'] = str(e)[:120]
    try:
        from aos_sentinel_pool import list_tasks
        checks['pool_open'] = len(list_tasks(limit=20).get('tasks') or [])
    except Exception as e:
        checks['pool_error'] = str(e)[:120]
    try:
        import subprocess
        r = subprocess.run(
            ['git', 'branch', '--list'], cwd=str(ROOT),
            capture_output=True, text=True, timeout=10)
        branches = [b.strip().lstrip('* ') for b in (r.stdout or '').splitlines() if b.strip()]
        checks['git_branches_sample'] = branches[:12]
    except Exception as e:
        checks['git_error'] = str(e)[:120]

    dupe = (checks.get('dupe_gate') or {}).get('decision')
    blocked = dupe in ('block', 'duplicate', 'exists')
    return {
        'ok': not blocked,
        'blocked': blocked,
        'reason': (checks.get('dupe_gate') or {}).get('reason'),
        'checks': checks,
        'at': now(),
    }


def request_collab(*, topic: str, initiator: str = 'system',
                   project_id: str = 'veltrix-aos') -> dict:
    from aos_liberty_freedom import allow
    a = allow('collab')
    if not a.get('ok'):
        return {'ok': False, 'error': 'freedom_denied', 'level': a.get('level')}
    pf = preflight(project_id, topic=topic)
    if pf.get('blocked'):
        return {'ok': False, 'error': 'duplicate_blocked', 'preflight': pf}
    from aos_nexus_bus import send as bus_send
    key = hashlib.sha256(topic.encode()).hexdigest()[:12]
    sent = []
    for pair in (('cursor', 'codex'), ('codex', 'deepseek'), ('deepseek', 'cursor')):
        r = bus_send(
            pair[0], pair[1], 'assist',
            f'[{initiator}] LIBERTY 临时组队：{topic[:600]}',
            project_id=project_id, priority='high',
            dedupe_key=f'liberty-team:{key}:{pair[0]}:{pair[1]}',
        )
        sent.append({'from': pair[0], 'to': pair[1], 'ok': bool(r.get('ok', True)), 'id': r.get('id')})
    out = {'ok': True, 'sent': sent, 'preflight': pf, 'dedupe_key': key, 'at': now()}
    _write(RECEIPTS / f'collab-{key}.json', out)
    return out


def start_explore(*, topic: str, by: str = 'system',
                  project_id: str = 'veltrix-aos', budget_units: int = 3) -> dict:
    """隔离登记探索任务；不擅自开高成本正式项目。"""
    from aos_liberty_freedom import allow
    a = allow('explore')
    if not a.get('ok'):
        return {'ok': False, 'error': 'freedom_denied', 'level': a.get('level')}
    if budget_units > 5:
        return {'ok': False, 'error': 'budget_cap', 'max': 5}
    pf = preflight(project_id, topic=topic)
    if pf.get('blocked'):
        return {'ok': False, 'error': 'duplicate_blocked', 'preflight': pf}

    eid = 'EX-' + hashlib.sha256((topic + now()).encode()).hexdigest()[:10]
    doc = {
        'id': eid,
        'topic': topic[:800],
        'project_id': project_id,
        'by': by,
        'budget_units': budget_units,
        'isolation': True,
        'status': 'registered',
        'formal_project_started': False,
        'at': now(),
        'preflight': pf,
        'note': '探索仅在隔离登记；成果可成建议/原型，不得耗尽用户额度',
    }
    path = _write(EXPLORE / f'{eid}.json', doc)
    # 写入 SENTINEL 候选池（低风险建议，不自动高成本立项）
    try:
        from aos_sentinel_pool import ingest
        ingest(
            findings=[{
                'title': f'[探索] {topic[:80]}',
                'source': 'liberty_explore',
                'risk': 'low',
                'meta': {'explore_id': eid, 'isolation': True},
            }],
            opportunities=[],
        )
    except Exception:
        pass
    return {'ok': True, 'explore_id': eid, 'path': str(path), 'doc': doc}


def discover_and_propose(*, project_id: str = 'veltrix-aos') -> dict:
    """F1+：主动发现并（按自由度）建议或登记，不虚报执行。"""
    from aos_liberty_freedom import allow, caps
    if not allow('discover').get('ok'):
        return {'ok': False, 'error': 'freedom_denied', 'caps': caps()}
    pf = preflight(project_id)
    findings = []
    try:
        from aos_sentinel_discover import discover
        d = discover()
        findings = (d.get('findings') or [])[:8]
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200], 'preflight': pf}
    c = caps()
    auto = bool(c.get('auto_exec_low'))
    return {
        'ok': True,
        'findings_n': len(findings),
        'findings': findings,
        'will_auto_exec_low': auto,
        'preflight': pf,
        'caps': c,
        'at': now(),
        'note': '发现结果来自真实 discover；高风险仍须审批',
    }


def handoff_active(*, from_agent: str, to_agent: str, note: str = '',
                   project_id: str = 'veltrix-aos') -> dict:
    """真实交接：走 nexus_handoff，禁止口头冒充。"""
    from aos_liberty_freedom import allow
    if not allow('collab').get('ok'):
        return {'ok': False, 'error': 'freedom_denied'}
    try:
        from aos_nexus_handoff import create_pack
        return create_pack(
            from_agent=from_agent, to_agent=to_agent, project_id=project_id,
            user_request=note or 'LIBERTY 自主交接',
            goal=note or '继续推进当前焦点任务',
            done=[], remaining=['按交接包继续执行'],
            next_steps=['读取交接包', '检查 Nexus 状态与功能资产', '在授权内继续'],
        )
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200]}
