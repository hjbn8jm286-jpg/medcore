#!/usr/bin/env python3
"""TITAN T2 · Architecture Intelligence + Dependency 粗分析（基于真实源码）。"""
from __future__ import annotations

import ast
import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'titan' / 'arch'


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


SKIP = {'.git', 'node_modules', '__pycache__', '.venv', 'dist', 'build', 'Validation',
        'DerivedData', '.build'}


def _iter_py(root: Path, limit: int = 400):
    n = 0
    for p in root.rglob('*.py'):
        if any(s in p.parts for s in SKIP):
            continue
        yield p
        n += 1
        if n >= limit:
            break


def analyze_python_tree(root: str | Path, *, project_id: str = 'unknown') -> dict:
    root = Path(root).expanduser().resolve()
    if not root.is_dir():
        return {'ok': False, 'error': 'not_a_directory', 'root': str(root)}

    modules = {}
    imports = []
    functions = 0
    classes = 0
    risks = []

    for p in _iter_py(root):
        rel = str(p.relative_to(root))
        try:
            src = p.read_text(encoding='utf-8', errors='replace')
            tree = ast.parse(src)
        except SyntaxError as e:
            risks.append({'file': rel, 'kind': 'syntax_error', 'detail': str(e)[:120]})
            continue
        except OSError:
            continue
        mod_imports = []
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for a in node.names:
                    mod_imports.append(a.name.split('.')[0])
            elif isinstance(node, ast.ImportFrom):
                if node.module:
                    mod_imports.append(node.module.split('.')[0])
            elif isinstance(node, ast.FunctionDef):
                functions += 1
            elif isinstance(node, ast.ClassDef):
                classes += 1
        modules[rel] = {
            'imports': sorted(set(mod_imports))[:40],
            'lines': src.count('\n') + 1,
        }
        for m in mod_imports:
            imports.append({'from': rel, 'import': m})

    # internal deps among analyzed files
    basenames = {Path(k).stem: k for k in modules}
    edges = []
    for rel, info in modules.items():
        for imp in info['imports']:
            if imp in basenames and basenames[imp] != rel:
                edges.append({'src': rel, 'dst': basenames[imp], 'via': imp})

    # debt heuristics
    for rel, info in modules.items():
        if info['lines'] > 800:
            risks.append({'file': rel, 'kind': 'large_file', 'lines': info['lines']})
        if 'eval' in info['imports'] or 'pickle' in info['imports']:
            risks.append({'file': rel, 'kind': 'sensitive_import', 'imports': info['imports']})

    report = {
        'schema': 'veltrix.titan.arch/v1',
        'id': 'AR-' + uuid.uuid4().hex[:10],
        'project_id': project_id,
        'root': str(root),
        'at': now(),
        'stats': {
            'files': len(modules),
            'functions': functions,
            'classes': classes,
            'import_edges': len(edges),
        },
        'modules': modules,
        'dependency_edges': edges[:500],
        'risks': risks[:100],
        'diagrams': {
            'module_relation_mermaid': _mermaid(edges[:80]),
            'note': '基于 AST import；非完整运行时依赖',
        },
        'adr_stub': [],
        'migration_hints': [],
    }
    if risks:
        report['migration_hints'].append('先处理 syntax_error / large_file 再改架构')
    path = OUT / f'{report["id"]}.json'
    _write(path, report)
    # compact markdown
    md = OUT / f'{report["id"]}.md'
    md.write_text(
        f"# Architecture Report {report['id']}\n\n"
        f"Root: `{root}`\n\n"
        f"Files: {len(modules)}  Functions: {functions}  Classes: {classes}\n\n"
        f"## Module relations\n\n```mermaid\n{report['diagrams']['module_relation_mermaid']}\n```\n\n"
        f"## Risks\n\n" + '\n'.join(f"- {r}" for r in risks[:30]) + '\n',
        encoding='utf-8')
    try:
        from aos_nexus_memory import put
        put('project_long', {'arch_report': report['id'], 'stats': report['stats']},
            project_id=project_id, source='ai_suggestion', agent='system', tags=['titan', 'arch'])
    except Exception:
        pass
    return {'ok': True, 'report': report, 'path': str(path), 'md': str(md)}


def _mermaid(edges: list) -> str:
    lines = ['graph LR']
    seen = set()
    for e in edges:
        a = re.sub(r'[^A-Za-z0-9_]', '_', Path(e['src']).stem)[:24]
        b = re.sub(r'[^A-Za-z0-9_]', '_', Path(e['dst']).stem)[:24]
        key = (a, b)
        if key in seen:
            continue
        seen.add(key)
        lines.append(f'  {a} --> {b}')
    if len(lines) == 1:
        lines.append('  empty[no_internal_edges]')
    return '\n'.join(lines)


def propose_architectures(objective: str, evidence: dict | None = None) -> dict:
    """三 AI 逻辑方案（交叉论证框架）；最终按证据选，不投票。"""
    evidence = evidence or {}
    proposals = [
        {
            'by': 'cursor',
            'role': '首席架构师',
            'title': '渐进模块化',
            'summary': '在现有结构上抽接口与边界，分阶段拆分，优先保功能基线。',
            'fit': '适合已有大型代码、需防重复开发',
        },
        {
            'by': 'codex',
            'role': '核心开发工程师',
            'title': '隔离重写热点',
            'summary': '仅对瓶颈子系统隔离重写，其余适配层兼容。',
            'fit': '适合局部债务集中、有清晰边界',
        },
        {
            'by': 'deepseek',
            'role': '安全审查员',
            'title': '契约先行',
            'summary': '先冻结 API/数据契约与回归套件，再迁移实现。',
            'fit': '适合跨 AI 并行与迁移场景',
        },
    ]
    # 选择：有真实 arch 风险则偏渐进；从零产品则契约先行
    choice = proposals[0]
    if re.search(r'从零|新软件|平台', objective):
        choice = proposals[2]
    if evidence.get('stats', {}).get('files', 0) > 50:
        choice = proposals[0]
    if evidence.get('risks') and any(r.get('kind') == 'large_file' for r in evidence.get('risks', [])):
        choice = proposals[0]
    return {
        'ok': True,
        'objective': objective,
        'proposals': proposals,
        'selected': choice,
        'selection_rule': '依据代码体量/风险证据，非简单投票',
    }
