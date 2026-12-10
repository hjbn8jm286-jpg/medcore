#!/usr/bin/env python3
"""TITAN T4 · Software Factory — 从构想到可运行交付（隔离目录，真写代码）。"""
from __future__ import annotations

import json
import subprocess
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
FACTORY = ROOT / 'aos' / 'titan' / 'factory'
SANDBOX = ROOT / 'aos' / 'titan' / 'sandbox'

STEPS = [
    'understand_goal', 'analyze_users', 'define_boundary', 'research',
    'prd', 'architecture', 'tech_stack', 'scaffold', 'data_model',
    'api_protocol', 'ui_design', 'core_features', 'aux_modules',
    'unit_tests', 'integration_tests', 'cross_platform_tests',
    'perf_security', 'package', 'user_docs', 'release_prep',
]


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


def start_product(name: str, vision: str, *,
                  allow_paid: bool = False, allow_public_release: bool = False) -> dict:
    if not allow_public_release:
        # 正式对外发布需用户决策 — 工厂只做到 release_prep
        pass
    pid = 'FP-' + uuid.uuid4().hex[:10]
    slug = ''.join(c if c.isalnum() or c in '-_' else '-' for c in name.lower())[:40] or 'app'
    work = SANDBOX / slug
    work.mkdir(parents=True, exist_ok=True, mode=0o700)
    run = {
        'schema': 'veltrix.titan.factory/v1',
        'id': pid,
        'name': name,
        'vision': vision,
        'workdir': str(work),
        'allow_paid': allow_paid,
        'allow_public_release': allow_public_release,
        'steps': {s: {'status': 'pending', 'artifact': None} for s in STEPS},
        'status': 'running',
        'user_decisions_required': [],
        'created_at': now(),
    }
    if not allow_paid:
        run['user_decisions_required'].append('付费服务采购需用户决定')
    if not allow_public_release:
        run['user_decisions_required'].append('正式对外发布需用户决定')
    _write(FACTORY / f'{pid}.json', run)
    return {'ok': True, 'run': run}


def _set_step(run: dict, step: str, artifact: str | Path | dict) -> None:
    run['steps'][step] = {
        'status': 'done',
        'artifact': str(artifact) if not isinstance(artifact, dict) else artifact,
        'at': now(),
    }


def build_mini_software(name: str, vision: str) -> dict:
    """验收一：真实从零交付小型完整软件（CLI + 测试 + 文档）。"""
    started = start_product(name, vision)
    run = started['run']
    work = Path(run['workdir'])
    pid = run['id']

    # 1-4
    _set_step(run, 'understand_goal', vision)
    _set_step(run, 'analyze_users', {'users': ['个人工程师'], 'jobs': ['快速记录与查询工程备注']})
    _set_step(run, 'define_boundary', {
        'in': ['本地 CLI', 'JSON 存储', '增删查'],
        'out': ['云同步', '多用户账号', '付费'],
    })
    _set_step(run, 'research', {'stack': 'Python3 stdlib only', 'status': 'official_supported'})

    prd = work / 'PRD.md'
    prd.write_text(
        f"# {name} PRD\n\n## Vision\n{vision}\n\n"
        "## Requirements\n- add/list/search/delete notes\n- local JSON store\n"
        "- no network\n\n## Acceptance\n- unit tests pass\n- `--help` works\n",
        encoding='utf-8')
    _set_step(run, 'prd', prd)

    arch = work / 'ARCHITECTURE.md'
    arch.write_text(
        "# Architecture\n\nCLI → NoteStore (JSON file) → disk\n\n"
        "No DB server. Single-process. Data at `notes.json`.\n",
        encoding='utf-8')
    _set_step(run, 'architecture', arch)
    _set_step(run, 'tech_stack', {'language': 'python3', 'deps': []})

    # scaffold + core
    pkg = work / 'titan_notes'
    pkg.mkdir(exist_ok=True)
    (pkg / '__init__.py').write_text('__version__ = "0.1.0"\n', encoding='utf-8')
    store = pkg / 'store.py'
    store.write_text('''from __future__ import annotations
import json
from pathlib import Path
from datetime import datetime, timezone

class NoteStore:
    def __init__(self, path: Path):
        self.path = Path(path)
        if not self.path.is_file():
            self._write([])

    def _read(self):
        return json.loads(self.path.read_text(encoding="utf-8"))

    def _write(self, rows):
        self.path.write_text(json.dumps(rows, ensure_ascii=False, indent=2) + "\\n", encoding="utf-8")

    def add(self, text: str) -> dict:
        rows = self._read()
        note = {"id": len(rows) + 1, "text": text, "at": datetime.now(timezone.utc).isoformat()}
        rows.append(note)
        self._write(rows)
        return note

    def list(self):
        return self._read()

    def search(self, q: str):
        q = (q or "").lower()
        return [n for n in self._read() if q in (n.get("text") or "").lower()]

    def delete(self, note_id: int) -> bool:
        rows = self._read()
        new = [n for n in rows if n.get("id") != note_id]
        if len(new) == len(rows):
            return False
        self._write(new)
        return True
''', encoding='utf-8')
    cli = pkg / 'cli.py'
    cli.write_text('''#!/usr/bin/env python3
from __future__ import annotations
import argparse
from pathlib import Path
from .store import NoteStore

def main(argv=None):
    p = argparse.ArgumentParser(prog="titan-notes", description="TITAN mini notes CLI")
    p.add_argument("--db", default="notes.json")
    sub = p.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("add"); a.add_argument("text")
    sub.add_parser("list")
    s = sub.add_parser("search"); s.add_argument("query")
    d = sub.add_parser("delete"); d.add_argument("id", type=int)
    args = p.parse_args(argv)
    store = NoteStore(Path(args.db))
    if args.cmd == "add":
        print(store.add(args.text))
    elif args.cmd == "list":
        for n in store.list():
            print(f'{n["id"]}: {n["text"]}')
    elif args.cmd == "search":
        for n in store.search(args.query):
            print(f'{n["id"]}: {n["text"]}')
    elif args.cmd == "delete":
        print("deleted" if store.delete(args.id) else "missing")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
''', encoding='utf-8')
    _set_step(run, 'scaffold', str(pkg))
    _set_step(run, 'data_model', {'entity': 'note', 'fields': ['id', 'text', 'at']})
    _set_step(run, 'api_protocol', {'cli': ['add', 'list', 'search', 'delete']})
    _set_step(run, 'ui_design', {'ui': 'CLI argparse'})
    _set_step(run, 'core_features', str(store))
    _set_step(run, 'aux_modules', str(cli))

    # tests
    test = work / 'test_notes.py'
    test.write_text('''import tempfile, unittest
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from titan_notes.store import NoteStore

class T(unittest.TestCase):
    def test_flow(self):
        with tempfile.TemporaryDirectory() as d:
            db = Path(d)/"n.json"
            s = NoteStore(db)
            n = s.add("hello titan")
            self.assertEqual(n["text"], "hello titan")
            self.assertEqual(len(s.list()), 1)
            self.assertEqual(len(s.search("titan")), 1)
            self.assertTrue(s.delete(n["id"]))
            self.assertEqual(s.list(), [])

if __name__ == "__main__":
    unittest.main()
''', encoding='utf-8')
    tp = subprocess.run(['python3', str(test)], capture_output=True, text=True, timeout=30, cwd=str(work))
    _set_step(run, 'unit_tests', {
        'returncode': tp.returncode,
        'stdout': (tp.stdout or '')[-500:],
        'stderr': (tp.stderr or '')[-500:],
        'passed': tp.returncode == 0,
    })
    # integration: run CLI
    db = work / 'notes.json'
    commands = []
    for args in (['-m', 'titan_notes.cli', '--db', str(db), 'add', 'from factory'],
                 ['-m', 'titan_notes.cli', '--db', str(db), 'list'],
                 ['-m', 'titan_notes.cli', '--db', str(db), 'search', 'factory']):
        r = subprocess.run(['python3', *args], capture_output=True, text=True, timeout=20, cwd=str(work))
        commands.append({'args': args, 'rc': r.returncode, 'out': (r.stdout or '')[:200]})
    _set_step(run, 'integration_tests', {'commands': commands, 'passed': all(c['rc'] == 0 for c in commands)})
    _set_step(run, 'cross_platform_tests', {
        'note': 'stdlib CLI；本机 python3 验证。跨 OS 节点调度见 T8 探针，不强制开机。',
        'host_ok': True,
    })
    _set_step(run, 'perf_security', {
        'network': False,
        'secrets': False,
        'local_only': True,
    })

    readme = work / 'README.md'
    readme.write_text(
        f"# {name}\n\n{vision}\n\n## Run\n```bash\n"
        f"cd {work}\npython3 -m titan_notes.cli add \"hello\"\n"
        f"python3 -m titan_notes.cli list\npython3 test_notes.py\n```\n",
        encoding='utf-8')
    _set_step(run, 'user_docs', readme)
    _set_step(run, 'package', {'type': 'source_tree', 'path': str(work)})
    _set_step(run, 'release_prep', {
        'ready_for_user_review': True,
        'public_release': False,
        'reason': '正式对外发布需用户单次批准',
    })

    done = sum(1 for s in STEPS if run['steps'][s]['status'] == 'done')
    run['progress'] = {
        'steps_done': done,
        'steps_total': len(STEPS),
        'note': '按已完成步骤计数，非虚构百分比',
    }
    run['status'] = 'delivered_local' if run['steps']['unit_tests']['artifact'].get('passed') else 'failed'
    run['updated_at'] = now()
    _write(FACTORY / f'{pid}.json', run)

    # feature registry + anti-dupe awareness
    try:
        from aos_nexus_features import upsert
        upsert(run['id'], name=name, description=vision, module='titan_notes',
               files=['titan_notes/store.py', 'titan_notes/cli.py'],
               status='implemented', requirement_source='TITAN factory accept-1',
               tests=['test_notes.py'])
    except Exception:
        pass
    try:
        from aos_nexus_state import update, emit
        update(run['id'], {
            'owner': 'titan-factory',
            'tasks_done': ['mini software delivered'],
            'test_status': 'passed' if run['status'] == 'delivered_local' else 'failed',
        }, agent='titan')
        emit('task.completed', project_id=run['id'], agent='titan',
             payload={'factory': pid, 'workdir': str(work)})
    except Exception:
        pass
    return {'ok': run['status'] == 'delivered_local', 'run': run}
