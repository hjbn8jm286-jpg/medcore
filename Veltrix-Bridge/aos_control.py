#!/usr/bin/env python3
"""VELTRIX AOS · 全局控制面：紧急停止 / 恢复 / 租约清扫 / 资源门禁快照。

复用 vos_kernel.pause、flow.pause_all、lease、resources。不杀正在跑的构建进程；
紧急停止 = 停止新调度 + 暂停队列。用户最高控制权入口。
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
AOS = ROOT / 'aos'
AUDIT = AOS / 'control' / 'audit.jsonl'
BRIDGE = Path(__file__).resolve().parent


def now():
    return datetime.now(timezone.utc).isoformat()


def _audit(event: dict):
    AUDIT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    event = dict(event)
    event.setdefault('at', now())
    event.setdefault('id', uuid.uuid4().hex)
    with AUDIT.open('a', encoding='utf-8') as fh:
        fh.write(json.dumps(event, ensure_ascii=False) + '\n')
    return event


def _py(module_args, timeout=60):
    cmd = [sys.executable, str(BRIDGE / module_args[0]), *module_args[1:]]
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)


def emergency_stop(reason: str = 'user') -> dict:
    """全局紧急停止：vosd pause + flow pause_all。不强制 kill 活跃编译。"""
    result = {'action': 'emergency_stop', 'reason': reason, 'steps': []}

    # vosd / vos_kernel
    try:
        r = _py(['vos_kernel.py', 'pause'])
        result['steps'].append({
            'target': 'vos_kernel',
            'ok': r.returncode == 0,
            'stdout': (r.stdout or '')[:200],
            'stderr': (r.stderr or '')[:200],
        })
    except Exception as exc:  # noqa: BLE001
        result['steps'].append({'target': 'vos_kernel', 'ok': False, 'error': str(exc)[:200]})

    # flow queue
    try:
        import flow
        doc = flow.load()
        changed = flow.pause_all(doc)
        flow.save(doc)
        result['steps'].append({
            'target': 'flow',
            'ok': True,
            'paused_flag': doc.get('paused'),
            'tasks_paused': [t.get('id') for t in changed] if isinstance(changed, list) else changed,
        })
    except Exception as exc:  # noqa: BLE001
        result['steps'].append({'target': 'flow', 'ok': False, 'error': str(exc)[:200]})

    # cognitive stop (best effort)
    try:
        r = _py(['cognitive.py', 'stop'])
        result['steps'].append({
            'target': 'cognitive',
            'ok': r.returncode == 0,
            'stdout': (r.stdout or '')[:200],
            'stderr': (r.stderr or '')[:200],
        })
    except Exception as exc:  # noqa: BLE001
        result['steps'].append({'target': 'cognitive', 'ok': False, 'error': str(exc)[:200]})

    result['ok'] = all(s.get('ok') for s in result['steps'] if s.get('target') in ('vos_kernel', 'flow'))
    _audit(result)
    path = AOS / 'control' / 'LAST-STOP.json'
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    path.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding='utf-8')
    return result


def resume(reason: str = 'user') -> dict:
    result = {'action': 'resume', 'reason': reason, 'steps': []}
    try:
        r = _py(['vos_kernel.py', 'resume'])
        result['steps'].append({
            'target': 'vos_kernel',
            'ok': r.returncode == 0,
            'stdout': (r.stdout or '')[:200],
            'stderr': (r.stderr or '')[:200],
        })
    except Exception as exc:  # noqa: BLE001
        result['steps'].append({'target': 'vos_kernel', 'ok': False, 'error': str(exc)[:200]})

    try:
        import flow
        doc = flow.load()
        resumed = flow.resume_all(doc)
        flow.save(doc)
        result['steps'].append({
            'target': 'flow',
            'ok': True,
            'paused_flag': doc.get('paused'),
            'tasks_resumed': resumed,
        })
    except Exception as exc:  # noqa: BLE001
        result['steps'].append({'target': 'flow', 'ok': False, 'error': str(exc)[:200]})

    result['ok'] = all(s.get('ok') for s in result['steps'] if s.get('target') in ('vos_kernel', 'flow'))
    _audit(result)
    path = AOS / 'control' / 'LAST-RESUME.json'
    path.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding='utf-8')
    return result


def sweep_expired_leases() -> dict:
    """清扫已过期且未受保护的租约文件（不碰活跃租约）。"""
    import lease
    rows = lease.list_all()['leases']
    released = []
    kept = []
    for row in rows:
        if row.get('expired') and not row.get('protected'):
            out = lease.release(row['node'], reason='aos_control sweep expired')
            released.append(out)
        else:
            kept.append({'node': row['node'], 'protected': row.get('protected'),
                         'remaining': row.get('remaining_seconds')})
    result = {'action': 'sweep_expired_leases', 'released': released, 'kept': kept,
              'released_count': len(released)}
    _audit(result)
    return result


def status() -> dict:
    import resources
    import lease
    gate = resources.gate()
    pressure = resources.pressure()
    leases = lease.list_all()
    vos = {}
    try:
        r = _py(['vos_kernel.py', 'status'])
        if r.returncode == 0 and r.stdout.strip():
            # status may be text or json
            try:
                vos = json.loads(r.stdout)
            except ValueError:
                vos = {'raw': r.stdout.strip()[:500]}
    except Exception as exc:  # noqa: BLE001
        vos = {'error': str(exc)[:160]}
    flow_state = {}
    try:
        import flow
        doc = flow.load()
        flow_state = {
            'paused': doc.get('paused'),
            'task_count': len(doc.get('tasks', {})),
            'by_state': {},
        }
        for t in doc.get('tasks', {}).values():
            flow_state['by_state'][t['state']] = flow_state['by_state'].get(t['state'], 0) + 1
    except Exception as exc:  # noqa: BLE001
        flow_state = {'error': str(exc)[:160]}
    return {
        'at': now(),
        'pressure': pressure,
        'gate': gate,
        'leases': leases,
        'vos_kernel': vos,
        'flow': flow_state,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description='VELTRIX AOS 全局控制')
    sub = parser.add_subparsers(dest='action', required=True)
    p = sub.add_parser('stop', help='紧急停止（vosd+flow；不杀活跃编译）')
    p.add_argument('--reason', default='user')
    p.add_argument('--confirm', action='store_true', help='必须显式确认')
    r = sub.add_parser('resume', help='恢复调度')
    r.add_argument('--reason', default='user')
    r.add_argument('--confirm', action='store_true')
    sub.add_parser('status', help='资源/租约/队列/内核快照')
    sub.add_parser('sweep-leases', help='清扫过期租约')
    a = parser.parse_args(argv)

    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return
    if a.action == 'sweep-leases':
        print(json.dumps(sweep_expired_leases(), ensure_ascii=False, indent=2))
        return
    if a.action == 'stop':
        if not a.confirm:
            raise SystemExit('拒绝：紧急停止需要 --confirm')
        print(json.dumps(emergency_stop(a.reason), ensure_ascii=False, indent=2))
        return
    if a.action == 'resume':
        if not a.confirm:
            raise SystemExit('拒绝：恢复需要 --confirm')
        print(json.dumps(resume(a.reason), ensure_ascii=False, indent=2))
        return


if __name__ == '__main__':
    main()
