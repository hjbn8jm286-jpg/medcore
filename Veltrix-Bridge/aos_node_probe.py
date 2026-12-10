#!/usr/bin/env python3
"""GENESIS P2 · 跨节点只读探测（白名单命令；禁任意远程执行）。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
AUDIT = ROOT / 'aos' / 'receipts' / 'node_probe'

# 仅允许这些只读探测命令
SAFE_CMDS = {
    'uname': 'uname -a',
    'hostname': 'hostname',
    'uptime': 'uptime',
    'whoami': 'whoami',
    'pwd': 'pwd',
    'date': 'date -u',
}


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _audit(row: dict) -> None:
    AUDIT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = AUDIT / f"PROBE-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    path.write_text(json.dumps(row, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    try:
        path.chmod(0o600)
    except OSError:
        pass


def list_nodes() -> dict:
    try:
        import nodes
        if hasattr(nodes, 'inventory'):
            inv = nodes.inventory()
        elif hasattr(nodes, 'list_nodes'):
            inv = nodes.list_nodes()
        else:
            # fallback status-like
            from aos_remote import handle_command
            inv = handle_command('channels', {})
        return {'ok': True, 'inventory': inv}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200]}


def probe(node_id: str, *, kind: str = 'uname') -> dict:
    """对指定节点执行白名单只读命令；写审计回执。"""
    node_id = (node_id or '').strip().lower()
    kind = (kind or 'uname').strip().lower()
    if kind not in SAFE_CMDS:
        return {
            'ok': False, 'error': 'command_not_whitelisted',
            'allowed': sorted(SAFE_CMDS.keys()),
            'phase': 'awaiting_authorization',
        }
    cmd = SAFE_CMDS[kind]
    row = {
        'at': now(), 'node': node_id, 'kind': kind, 'cmd': cmd,
        'phase': 'running',
    }
    try:
        import nodes
        r = nodes.exec_command(node_id, cmd, timeout=45)
        ok = (r.get('status') in ('done', 'completed', 'ok', 'success')) or (
            r.get('exit_code') == 0)
        if r.get('status') == 'offline':
            ok = False
        row.update({
            'ok': ok,
            'phase': 'succeeded' if ok else 'failed',
            'result': {
                'status': r.get('status'),
                'exit_code': r.get('exit_code'),
                'output': (r.get('output') or '')[:800],
                'error': r.get('error'),
                'route': r.get('route'),
            },
        })
    except Exception as e:
        row.update({'ok': False, 'phase': 'failed', 'error': str(e)[:200]})
    _audit(row)
    try:
        from aos_experience import record_event
        record_event(
            kind='node_probe', ok=bool(row.get('ok')),
            summary=f"probe {node_id} {kind}",
            meta={'node': node_id, 'kind': kind, 'phase': row.get('phase')},
        )
    except Exception:
        pass
    return row


def handle_nl(text: str) -> dict | None:
    t = (text or '').strip()
    if not t:
        return None
    if re.search(r'(节点.*(在线|状态|列表)|有哪些节点|八个节点|探测所有节点)', t):
        inv = list_nodes()
        lines = ['【节点探测 · 只读】']
        items = []
        raw = inv.get('inventory')
        if isinstance(raw, dict):
            items = raw.get('nodes') or raw.get('channels') or []
            if isinstance(items, dict):
                items = [{'id': k, **(v if isinstance(v, dict) else {})} for k, v in items.items()]
        if isinstance(items, list) and items:
            for n in items[:12]:
                if isinstance(n, dict):
                    lines.append(
                        f"· {n.get('id') or n.get('name')}："
                        f"{'在线' if n.get('online') else '离线'}"
                    )
                else:
                    lines.append(f'· {n}')
        else:
            lines.append(inv.get('error') or str(raw)[:500] or '暂无节点清单')
        lines.append('')
        lines.append('只读探测例：「探测 mac 节点」「探测 windows uname」')
        lines.append('禁止任意远程命令；高风险仍须审批。')
        return {
            'ok': True, 'intent': 'node_probe', 'reply': '\n'.join(lines),
            'result': inv,
            'markup': {'inline_keyboard': [[
                {'text': '探测 mac', 'callback_data': 'np:probe:mac:uname'},
                {'text': '探测 windows', 'callback_data': 'np:probe:windows:uname'},
            ], [
                {'text': '节点列表', 'callback_data': 'np:list:'},
            ]]},
        }
    m = re.search(
        r'(探测|probe)\s*(mac|windows|debian|ubuntu|linux|macos-vm|arch)?\s*'
        r'(节点)?\s*(uname|hostname|uptime|whoami|pwd|date)?',
        t, re.I)
    if m or re.search(r'(探测\s*(mac|windows|debian))', t, re.I):
        node = 'mac'
        kind = 'uname'
        if m:
            node = (m.group(2) or 'mac').lower()
            kind = (m.group(4) or 'uname').lower()
        else:
            mm = re.search(r'(mac|windows|debian|ubuntu|macos-vm|arch)', t, re.I)
            if mm:
                node = mm.group(1).lower()
        if node in ('linux', 'ubuntu'):
            node = 'debian'
        r = probe(node, kind=kind)
        out_tail = ((r.get('result') or {}).get('output') or r.get('error') or '')[:400]
        reply = (
            f"节点探测 {node} / {kind}\n"
            f"阶段：{r.get('phase')} · {'成功' if r.get('ok') else '失败'}\n"
            f"{out_tail or '（无输出；节点可能离线）'}"
        )
        return {'ok': bool(r.get('ok')), 'intent': 'node_probe', 'reply': reply,
                'result': r}
    return None


def handle_callback(data: str) -> dict:
    raw = (data or '').strip()
    if not raw.startswith('np:'):
        return {'ok': False, 'error': 'not_node_probe'}
    parts = raw.split(':')
    # np:list: | np:probe:mac:uname
    if len(parts) >= 2 and parts[1] == 'list':
        return handle_nl('节点列表') or {'ok': False, 'reply': '节点列表失败'}
    if len(parts) >= 4 and parts[1] == 'probe':
        r = probe(parts[2], kind=parts[3])
        out_tail = ((r.get('result') or {}).get('output') or r.get('error') or '')[:400]
        return {
            'ok': bool(r.get('ok')),
            'reply': (
                f"节点探测 {parts[2]} / {parts[3]}\n"
                f"阶段：{r.get('phase')}\n{out_tail}"
            ),
            'result': r,
        }
    return {'ok': False, 'reply': '未知节点探测按钮'}
