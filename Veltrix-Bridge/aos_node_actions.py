#!/usr/bin/env python3
"""跨节点安全实操层：白名单动作 + 审计；禁止任意 shell。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
AUDIT = ROOT / 'aos' / 'receipts' / 'node_actions'

# 只读/低风险动作 → 真实命令模板
ACTIONS = {
    'uname': {'cmd': 'uname -a', 'risk': 'low'},
    'hostname': {'cmd': 'hostname', 'risk': 'low'},
    'uptime': {'cmd': 'uptime', 'risk': 'low'},
    'whoami': {'cmd': 'whoami', 'risk': 'low'},
    'pwd': {'cmd': 'pwd', 'risk': 'low'},
    'date': {'cmd': 'date -u', 'risk': 'low'},
    'df': {'cmd': 'df -h', 'risk': 'low'},
    'free': {'cmd': 'free -m || vm_stat || systeminfo', 'risk': 'low'},
    'ping_gateway': {'cmd': 'ping -c 1 127.0.0.1', 'risk': 'low'},
}


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _audit(row: dict) -> Path:
    AUDIT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = AUDIT / f"ACT-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}-{row.get('node','x')}.json"
    path.write_text(json.dumps(row, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def run_action(node_id: str, action: str) -> dict:
    node_id = (node_id or '').strip().lower()
    action = (action or '').strip().lower()
    if action not in ACTIONS:
        return {
            'ok': False, 'phase': 'awaiting_authorization',
            'error': 'action_not_whitelisted',
            'allowed': sorted(ACTIONS.keys()),
        }
    spec = ACTIONS[action]
    cmd = spec['cmd']
    row = {'at': now(), 'node': node_id, 'action': action, 'cmd': cmd,
           'risk': spec['risk'], 'phase': 'running'}
    try:
        import nodes
        r = nodes.exec_command(node_id, cmd, timeout=60)
        ok = (r.get('exit_code') == 0) or (r.get('status') in ('done', 'completed', 'ok', 'success'))
        if r.get('status') == 'offline':
            ok = False
        row.update({
            'ok': ok,
            'phase': 'succeeded' if ok else 'failed',
            'result': {
                'status': r.get('status'),
                'exit_code': r.get('exit_code'),
                'output': (r.get('output') or '')[:1200],
                'error': r.get('error'),
                'route': r.get('route'),
            },
        })
    except Exception as e:
        row.update({'ok': False, 'phase': 'failed', 'error': str(e)[:200]})
    path = _audit(row)
    row['receipt'] = str(path)
    try:
        from aos_experience import record_event
        record_event(
            kind='node_action', ok=bool(row.get('ok')),
            summary=f'{node_id}:{action}',
            meta={'node': node_id, 'action': action, 'phase': row.get('phase')},
        )
    except Exception:
        pass
    return row


def multi_probe(actions: list[str] | None = None,
                nodes_list: list[str] | None = None) -> dict:
    """对常见节点跑一组只读动作（默认 uname+hostname）。"""
    actions = actions or ['uname', 'hostname']
    nodes_list = nodes_list or ['mac', 'windows', 'debian', 'ubuntu', 'macos-vm', 'arch']
    results = []
    for n in nodes_list:
        for a in actions:
            results.append(run_action(n, a))
    ok_n = sum(1 for r in results if r.get('ok'))
    return {
        'ok': True,
        'n': len(results),
        'ok_n': ok_n,
        'fail_n': len(results) - ok_n,
        'results': results,
        'note': '白名单只读实操；非任意远程执行',
    }


def handle_nl(text: str) -> dict | None:
    t = (text or '').strip()
    if not t:
        return None
    if re.search(r'(跨节点实操|节点实操体检|全节点探测|探测全部节点)', t):
        r = multi_probe()
        lines = [
            f"跨节点实操体检：成功 {r['ok_n']}/{r['n']}",
            '（白名单只读；失败多为离线或中继限制）',
        ]
        for x in r['results']:
            if x.get('action') != 'uname':
                continue
            out = ((x.get('result') or {}).get('output') or x.get('error') or '')[:50].replace('\n', ' ')
            lines.append(f"· {x.get('node')}: {x.get('phase')} {out}")
        return {'ok': True, 'intent': 'node_actions', 'reply': '\n'.join(lines), 'result': r}

    m = re.search(
        r'(在|对)\s*(mac|windows|debian|ubuntu|macos-vm|arch)\s*'
        r'(执行|跑|探测)\s*(uname|hostname|uptime|whoami|pwd|date|df|free)?',
        t, re.I)
    if m:
        node = m.group(2).lower()
        action = (m.group(4) or 'uname').lower()
        r = run_action(node, action)
        out = ((r.get('result') or {}).get('output') or r.get('error') or '')[:400]
        return {
            'ok': bool(r.get('ok')), 'intent': 'node_actions',
            'reply': f"{node}/{action} → {r.get('phase')}\n{out}",
            'result': r,
        }
    # 「windows 磁盘」类
    m2 = re.search(r'(windows|debian|ubuntu|arch|macos-vm)\s*(磁盘|df|内存|free|uptime)', t, re.I)
    if m2:
        node = m2.group(1).lower()
        tip = m2.group(2).lower()
        action = 'df' if tip in ('磁盘', 'df') else (
            'free' if tip in ('内存', 'free') else (
                'uptime' if 'uptime' in tip or tip == 'uptime' else 'uname'))
        if tip in ('uptime',):
            action = 'uptime'
        r = run_action(node, action)
        out = ((r.get('result') or {}).get('output') or r.get('error') or '')[:400]
        return {
            'ok': bool(r.get('ok')), 'intent': 'node_actions',
            'reply': f"{node}/{action} → {r.get('phase')}\n{out}",
            'result': r,
        }
    return None
