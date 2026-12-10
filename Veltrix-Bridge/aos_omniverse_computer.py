#!/usr/bin/env python3
"""OMNIVERSE O5–O6 · Computer Action Layer（复用 apps/portal/nodes；禁假装成功）。"""
from __future__ import annotations

import json
import subprocess
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
REG = ROOT / 'aos' / 'omniverse' / 'app_actions.json'
ACTION_LOG = ROOT / 'aos' / 'omniverse' / 'action_receipts.jsonl'

# G4：真实动作阶段（计划/执行中/成功/失败/等待授权）
PHASE_PLANNED = 'planned'
PHASE_RUNNING = 'running'
PHASE_OK = 'succeeded'
PHASE_FAIL = 'failed'
PHASE_AUTH = 'awaiting_authorization'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _receipt(row: dict) -> dict:
    ACTION_LOG.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with ACTION_LOG.open('a', encoding='utf-8') as f:
        f.write(json.dumps(row, ensure_ascii=False, default=str) + '\n')
    return row


DEFAULT_ACTIONS = [
    {'app': 'Terminal', 'action': 'open', 'risk': 'low', 'via': 'open -a', 'verified': False},
    {'app': 'Finder', 'action': 'open', 'risk': 'low', 'via': 'open -a', 'verified': False},
    {'app': 'Safari', 'action': 'open', 'risk': 'low', 'via': 'open -a', 'verified': False},
    {'app': 'Cursor', 'action': 'open', 'risk': 'low', 'via': 'open -a', 'verified': False},
    {'app': 'Xcode', 'action': 'open', 'risk': 'med', 'via': 'open -a', 'verified': False},
    {'app': 'Notion', 'action': 'open', 'risk': 'low', 'via': 'open -a', 'verified': False},
]


def registry() -> dict:
    if REG.is_file():
        try:
            return json.loads(REG.read_text(encoding='utf-8'))
        except Exception:
            pass
    # 合并 apps.scan 结果（若可用）
    apps_list = []
    try:
        import apps
        shown = apps.show() if hasattr(apps, 'show') else {}
        apps_list = shown if isinstance(shown, list) else (shown.get('apps') or [])[:40]
    except Exception as e:
        apps_list = [{'error': str(e)[:80]}]
    doc = {
        'schema': 'veltrix.omniverse.app_actions/v1',
        'at': now(),
        'actions': DEFAULT_ACTIONS,
        'scanned_apps_sample': apps_list[:20] if isinstance(apps_list, list) else apps_list,
        'note': 'verified=False 表示尚未对本机实测该动作',
    }
    REG.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    REG.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    try:
        REG.chmod(0o600)
    except OSError:
        pass
    return doc


def open_app(name: str, *, dry_run: bool = False) -> dict:
    """启动应用；返回真实 subprocess 结果（带 G4 阶段字段）。"""
    name = (name or '').strip()
    if not name:
        return _receipt({'ok': False, 'phase': PHASE_FAIL, 'error': 'empty_app', 'at': now()})
    # 高风险应用不默认静默
    blocked = {'System Settings', '系统设置', 'Keychain Access'}
    if name in blocked:
        return _receipt({
            'ok': False, 'phase': PHASE_AUTH, 'error': 'needs_explicit_approval',
            'app': name, 'at': now(),
        })
    if dry_run:
        return _receipt({
            'ok': True, 'phase': PHASE_PLANNED, 'dry_run': True,
            'cmd': ['open', '-a', name], 'app': name, 'at': now(),
        })
    try:
        running = {'ok': True, 'phase': PHASE_RUNNING, 'app': name, 'at': now()}
        _receipt(running)
        p = subprocess.run(['open', '-a', name], capture_output=True, text=True, timeout=30)
        ok = p.returncode == 0
        # 更新注册表 verified
        doc = registry()
        for a in doc.get('actions') or []:
            if a.get('app', '').lower() == name.lower() and a.get('action') == 'open':
                a['verified'] = ok
                a['last_result'] = {'rc': p.returncode, 'at': now()}
        REG.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
        return _receipt({
            'ok': ok,
            'phase': PHASE_OK if ok else PHASE_FAIL,
            'app': name,
            'stderr': (p.stderr or '')[:200],
            'at': now(),
            'note': '以 open 退出码为准，不把“已发送命令”当成成功 UI 状态',
        })
    except Exception as e:
        return _receipt({'ok': False, 'phase': PHASE_FAIL, 'error': str(e)[:200],
                         'app': name, 'at': now()})


def node_status() -> dict:
    try:
        from aos_remote import handle_command
        return {'ok': True, 'result': handle_command('channels', {})}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:160]}


def run_on_node(node_id: str, command: str, *, approve_high: bool = False) -> dict:
    """跨节点执行入口：委托 nodes/remote；高风险须审批。"""
    if not approve_high and any(x in (command or '') for x in ('rm -rf', 'shutdown', 'diskutil')):
        return _receipt({
            'ok': False, 'phase': PHASE_AUTH, 'error': 'hard_risk_blocked',
            'node': node_id, 'at': now(),
        })
    try:
        import nodes
        _receipt({'ok': True, 'phase': PHASE_RUNNING, 'node': node_id,
                  'command': (command or '')[:120], 'at': now()})
        if hasattr(nodes, 'exec'):
            r = nodes.exec(node_id, command)
            return _receipt({'ok': True, 'phase': PHASE_OK, 'result': r,
                             'node': node_id, 'at': now()})
        if hasattr(nodes, 'run'):
            r = nodes.run(node_id, command)
            return _receipt({'ok': True, 'phase': PHASE_OK, 'result': r,
                             'node': node_id, 'at': now()})
    except Exception as e:
        return _receipt({
            'ok': False, 'phase': PHASE_FAIL, 'error': str(e)[:200],
            'gap': 'adapter_api_varies', 'node': node_id, 'at': now(),
        })
    return _receipt({'ok': False, 'phase': PHASE_FAIL, 'error': 'nodes_exec_unavailable',
                     'node': node_id, 'at': now()})
