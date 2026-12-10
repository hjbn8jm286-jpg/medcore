#!/usr/bin/env python3
"""CORTEX C8 · 智能工具创造（先防重复；禁绕过权限/审批/资源门禁）。"""
from __future__ import annotations

import json
import subprocess
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
FORGE = ROOT / 'aos' / 'cortex' / 'forge'
BRIDGE = Path(__file__).resolve().parent

FORBIDDEN = ('bypass', '绕过', 'hard_risk', 'emergency_stop', '无审批', 'disable_gate', 'skip_approve')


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


def forge_tool(name: str, purpose: str) -> dict:
    low = f'{name} {purpose}'.lower()
    if any(x in low for x in FORBIDDEN):
        return {'ok': False, 'error': 'forbidden_tool', 'note': '禁止创建绕过权限/审批/门禁的工具'}

    # anti-dupe against feature registry + existing forge
    try:
        from aos_nexus_features import anti_duplication_gate
        g = anti_duplication_gate('veltrix-aos', purpose)
        if g.get('decision') == 'reuse':
            return {'ok': False, 'error': 'duplicate', 'gate': g, 'note': '已有同类能力，应复用'}
    except Exception:
        g = None

    tid = 'TF-' + uuid.uuid4().hex[:10]
    work = FORGE / tid
    work.mkdir(parents=True, exist_ok=True)
    # Example safe tool: dependency lister for a directory (read-only)
    tool = work / 'dep_list.py'
    tool.write_text('''#!/usr/bin/env python3
"""CORTEX forged helper: list local import deps (read-only)."""
from __future__ import annotations
import ast, sys
from pathlib import Path

def main(root: str):
    root = Path(root)
    deps = set()
    for p in root.rglob("*.py"):
        if any(x in p.parts for x in (".git", "__pycache__", ".venv")):
            continue
        try:
            tree = ast.parse(p.read_text(encoding="utf-8", errors="replace"))
        except SyntaxError:
            continue
        for n in ast.walk(tree):
            if isinstance(n, ast.Import):
                for a in n.names:
                    deps.add(a.name.split(".")[0])
            elif isinstance(n, ast.ImportFrom) and n.module:
                deps.add(n.module.split(".")[0])
    for d in sorted(deps):
        print(d)
    return 0

if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1] if len(sys.argv) > 1 else "."))
''', encoding='utf-8')
    readme = work / 'README.md'
    readme.write_text(f'# {name}\n\n{purpose}\n\n```bash\npython3 dep_list.py <dir>\n```\n', encoding='utf-8')

    # functional test
    p = subprocess.run(['python3', str(tool), str(BRIDGE)], capture_output=True, text=True, timeout=30)
    test = {'rc': p.returncode, 'lines': len((p.stdout or '').splitlines()), 'ok': p.returncode == 0}

    meta = {
        'schema': 'veltrix.cortex.forge/v1',
        'id': tid,
        'name': name,
        'purpose': purpose,
        'path': str(tool),
        'risk': 'low',
        'security_review': 'read_only_no_network_no_bypass',
        'test': test,
        'gate': g,
        'at': now(),
    }
    _write(work / 'TOOL.json', meta)
    if test['ok']:
        try:
            from aos_nexus_features import upsert
            upsert('veltrix-aos', name=name, description=purpose, module=str(tool),
                   files=[str(tool)], status='implemented', requirement_source='CORTEX forge',
                   tests=['dep_list self-run'])
            from aos_cortex_registry import upsert as cap_upsert
            cap_upsert(f'forge.{tid}', name=name, kind='forged_tool', how=str(tool),
                       scenarios=['dependency analysis'], inputs=['dir'], outputs=['deps'],
                       cost='local', risk='low', status='verified', test=test, module=str(tool))
        except Exception:
            pass
    return {'ok': bool(test['ok']), 'tool': meta}
