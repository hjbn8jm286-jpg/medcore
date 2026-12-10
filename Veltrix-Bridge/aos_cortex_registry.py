#!/usr/bin/env python3
"""CORTEX C0–C1 · Capability Registry — 发现/登记已授权能力（不读私人凭证）。"""
from __future__ import annotations

import json
import shutil
import subprocess
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
REG = ROOT / 'aos' / 'cortex' / 'capabilities.json'
PROBE = ROOT / 'aos' / 'receipts' / 'cortex-c0' / 'probe.json'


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


def load() -> dict:
    if REG.is_file():
        return json.loads(REG.read_text(encoding='utf-8'))
    return {'schema': 'veltrix.cortex.capabilities/v1', 'items': {}, 'updated_at': None}


def upsert(cap_id: str, *, name: str, kind: str, how: str, scenarios: list,
           inputs: list, outputs: list, cost: str, risk: str, status: str,
           test: dict | None = None, underused: bool = False,
           module: str | None = None) -> dict:
    reg = load()
    prev = reg['items'].get(cap_id, {})
    item = {
        'id': cap_id,
        'name': name,
        'kind': kind,
        'how': how,
        'scenarios': scenarios,
        'inputs': inputs,
        'outputs': outputs,
        'cost': cost,
        'risk': risk,
        'status': status,  # discovered|verified|wired|active|offline
        'test': test or prev.get('test'),
        'underused': underused,
        'module': module,
        'updated_at': now(),
    }
    reg['items'][cap_id] = item
    reg['updated_at'] = now()
    _write(REG, reg)
    return item


def _which(cmd: str) -> bool:
    return shutil.which(cmd) is not None


def _run_ok(cmd: list, timeout: int = 8) -> dict:
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return {'ok': p.returncode == 0, 'rc': p.returncode,
                'out': ((p.stdout or '') + (p.stderr or ''))[:200]}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:120]}


def scan_host() -> dict:
    """扫描本机已授权工具链（不读私人文件/凭证内容）。"""
    tools = {
        'python3': _which('python3'),
        'swift': _which('swift'),
        'git': _which('git'),
        'clang': _which('clang'),
        'gcc': _which('gcc'),
        'make': _which('make'),
        'java': _which('java'),
        'node': _which('node'),
        'docker': _which('docker'),
        'rustc': _which('rustc'),
        'go': _which('go'),
        'cmake': _which('cmake'),
        'ffmpeg_bundle': False,
        'speech_recognition': False,
    }
    try:
        import imageio_ffmpeg
        tools['ffmpeg_bundle'] = bool(imageio_ffmpeg.get_ffmpeg_exe())
    except Exception:
        pass
    try:
        import speech_recognition  # noqa: F401
        tools['speech_recognition'] = True
    except Exception:
        pass

    tests = {
        'python3': _run_ok(['python3', '-c', 'print(1)']),
        'git': _run_ok(['git', '--version']),
        'swift': _run_ok(['swift', '--version']),
    }

    # Applications names only (metadata), not private contents
    apps = []
    apps_dir = Path('/Applications')
    if apps_dir.is_dir():
        for p in sorted(apps_dir.iterdir()):
            if p.suffix == '.app':
                apps.append(p.name)
            if len(apps) >= 40:
                break

    # AOS / Nexus / Titan modules as capabilities
    bridge = Path(__file__).resolve().parent
    modules = sorted([p.name for p in bridge.glob('aos_*.py')])

    discovered = []
    for name, present in tools.items():
        cid = f'tool.{name}'
        status = 'verified' if present and (name not in tests or tests.get(name, {}).get('ok')) else (
            'discovered' if present else 'offline')
        if name in tests and present:
            status = 'verified' if tests[name].get('ok') else 'discovered'
        item = upsert(cid, name=name, kind='toolchain', how=f'CLI `{name}`',
                      scenarios=['build', 'script', 'devops'] if present else [],
                      inputs=['argv'], outputs=['stdout'], cost='local', risk='low',
                      status=status, test=tests.get(name), underused=(name in ('swift', 'java') and present),
                      module=None)
        discovered.append(item['id'])

    # seed known AOS stacks
    seeds = [
        ('aos.goal', 'Goal Engine', 'engine', 'aos_goal.submit', ['目标分解'], 'aos_goal.py', 'wired'),
        ('aos.nexus.nl', 'Nexus Human Link', 'interaction', 'aos_nexus.handle_nl', ['自然语言'], 'aos_nexus.py', 'wired'),
        ('aos.nexus.bus', 'Agent Bus', 'collab', 'aos_nexus_bus.send/receive', ['跨AI消息'], 'aos_nexus_bus.py', 'wired'),
        ('aos.nexus.features', 'Feature Registry', 'guard', 'anti_duplication_gate', ['防重复'], 'aos_nexus_features.py', 'wired'),
        ('aos.titan.factory', 'TITAN Software Factory', 'factory', 'build_mini_software', ['从零软件'], 'aos_titan_factory.py', 'wired'),
        ('aos.titan.siege', 'TITAN Deep Engineering', 'siege', 'start_siege', ['攻坚'], 'aos_titan_deep.py', 'wired'),
        ('aos.voice', 'Telegram Voice STT', 'sensor', 'aos_nexus_voice', ['语音指令'], 'aos_nexus_voice.py', 'verified'),
        ('aos.evolve', 'Evolution Sandbox', 'evolve', 'aos_evolve', ['受控进化'], 'aos_evolve.py', 'wired'),
        ('aos.workflows', 'Workflow Store', 'workflow', 'aos_workflows', ['可复用流程'], 'aos_workflows.py', 'wired'),
        ('aos.experience', 'Experience Store', 'memory', 'aos_experience', ['成败经验'], 'aos_experience.py', 'wired'),
    ]
    for cid, name, kind, how, sc, mod, st in seeds:
        upsert(cid, name=name, kind=kind, how=how, scenarios=sc, inputs=['goal'],
               outputs=['artifact'], cost='cpu+ai', risk='low-mid', status=st,
               test={'ok': (bridge / mod).is_file()}, underused=False, module=mod)
        discovered.append(cid)

    # underused: present tools not in active workflows
    underused = [i for i in load()['items'].values() if i.get('underused')]

    result = {
        'ok': True,
        'at': now(),
        'tools': tools,
        'tests': tests,
        'apps_sample': apps[:30],
        'aos_modules': len(modules),
        'registered': len(load()['items']),
        'underused': [{'id': u['id'], 'name': u['name']} for u in underused],
        'note': '未读取私人文件/凭证；仅工具存在性与公开应用名',
    }
    _write(PROBE, result)
    return result


def list_capabilities(*, status: str | None = None, underused_only: bool = False) -> dict:
    items = list(load().get('items', {}).values())
    if status:
        items = [i for i in items if i.get('status') == status]
    if underused_only:
        items = [i for i in items if i.get('underused')]
    return {'ok': True, 'n': len(items), 'items': items}


def mark_used(cap_id: str) -> dict:
    reg = load()
    if cap_id not in reg['items']:
        return {'ok': False, 'error': 'not_found'}
    reg['items'][cap_id]['underused'] = False
    reg['items'][cap_id]['status'] = 'active'
    reg['items'][cap_id]['last_used'] = now()
    reg['updated_at'] = now()
    _write(REG, reg)
    return {'ok': True, 'item': reg['items'][cap_id]}
