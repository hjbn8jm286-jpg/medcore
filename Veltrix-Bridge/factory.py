#!/usr/bin/env python3
"""VELTRIX Factory —— 自主软件工厂（最小可用版）。

  factory.py new --name hello --requirement "写一个计算斐波那契的 CLI" [--ai claude]
  factory.py build --name hello
  factory.py test --name hello
  factory.py archive --name hello
  factory.py list
"""
import argparse
import hashlib
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import ai_hub
import buildmatrix
import nodes

ROOT = Path.home() / 'Veltrix-Workspace' / 'factory'
VAULT = Path.home() / 'Veltrix-Workspace' / 'vault'


def now():
    return datetime.now(timezone.utc).isoformat()


def _extract_files(text):
    """从 AI 输出里提取 {文件名: 内容}。支持裸 JSON、markdown 围栏、{"files": {...}} 包装、逐文件代码块。"""
    import re as _re
    body = text or ''
    # 1) markdown 围栏里的 JSON
    for match in _re.finditer(r'```(?:json)?\s*(\{.*?\})\s*```', body, _re.S):
        try:
            obj = json.loads(match.group(1))
        except ValueError:
            continue
        if isinstance(obj, dict):
            if 'files' in obj and isinstance(obj['files'], dict):
                obj = obj['files']
            if any(str(k).endswith('.py') for k in obj):
                return {str(k): str(v) for k, v in obj.items() if isinstance(v, str)}
    # 2) 裸 JSON（朴素括号扫描）
    blocks, depth, start_at = [], 0, None
    for index, char in enumerate(body):
        if char == '{':
            if depth == 0:
                start_at = index
            depth += 1
        elif char == '}' and depth > 0:
            depth -= 1
            if depth == 0 and start_at is not None:
                blocks.append(body[start_at:index + 1])
                start_at = None
    for block in reversed(blocks):
        try:
            obj = json.loads(block)
        except ValueError:
            continue
        if isinstance(obj, dict):
            if 'files' in obj and isinstance(obj['files'], dict):
                obj = obj['files']
            if any(str(k).endswith('.py') for k in obj):
                return {str(k): str(v) for k, v in obj.items() if isinstance(v, str)}
    # 3) 逐文件代码块：### 文件名.py 或 **文件名.py** 后跟 ```python
    pattern = _re.compile(r'(?:^|\n)[#*`\s]*([A-Za-z0-9_./-]+\.py)[#*`\s]*\n+```(?:python)?\n(.*?)```', _re.S)
    found = {m.group(1): m.group(2) for m in pattern.finditer(body)}
    if found:
        return found
    return None


def new(name, requirement, ai='claude', timeout=240):
    prompt = ('根据需求生成可运行的 Python 项目。\n'
              '严格按以下格式输出，不要解释、不要推理：\n'
              '```json\n{"main.py": "源码", "test_main.py": "测试源码"}\n```\n'
              '只用标准库。\n需求：' + requirement)
    task = ai_hub.new_adapter_task(ai, prompt, [], mode='read-only', timeout=timeout)
    result = ai_hub.run_adapter_task(task)
    if result['status'] != 'completed':
        return {'ok': False, 'name': name, 'error': result.get('error') or 'AI 未完成'}
    files = _extract_files(result.get('output') or '')
    if not files:
        return {'ok': False, 'name': name, 'error': 'AI 输出中没有可解析的文件',
                'raw': (result.get('output') or '')[:400]}
    files.setdefault('README.md', '# ' + name + '\n\n需求：' + requirement + '\n')
    target = ROOT / name
    if target.exists():
        return {'ok': False, 'name': name, 'error': '项目已存在：' + str(target)}
    target.mkdir(parents=True, exist_ok=True)
    for filename, content in files.items():
        path = target / filename
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding='utf-8')
    (target / 'REQUIREMENT.md').write_text(
        '# 需求\n\n' + requirement + '\n\n## 验收标准\n\n- `python3 main.py` 可运行\n'
        '- `python3 test_main.py` 通过\n', encoding='utf-8')
    subprocess.run(['git', 'init', '-q'], cwd=target, capture_output=True)
    subprocess.run(['git', 'add', '.'], cwd=target, capture_output=True)
    subprocess.run(['git', '-c', 'user.email=factory@local', '-c', 'user.name=factory',
                    'commit', '-qm', 'factory: initial project'], cwd=target, capture_output=True)
    return {'ok': True, 'name': name, 'path': str(target), 'files': sorted(files),
            'provider': result.get('provider')}


WINDOWS_SSH = 'dangzihao@10.211.55.3'
WINDOWS_BASE = 'C:/Users/dangzihao/factory-'


def _win_sync(target, name):
    import tempfile
    sshc = ['-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'StrictHostKeyChecking=no',
            '-o', 'UserKnownHostsFile=/dev/null', '-i', str(Path.home() / '.ssh/medcore-mesh/id_ed25519')]
    remote_dir = WINDOWS_BASE + name
    subprocess.run(['ssh'] + sshc + [WINDOWS_SSH,
                    'New-Item -ItemType Directory -Force -Path "%s" | Out-Null' % remote_dir],
                   capture_output=True, text=True, timeout=60)
    with tempfile.NamedTemporaryFile(suffix='.tar.gz', delete=False) as handle:
        tarball = handle.name
    subprocess.run(['tar', '-C', str(target), '-czf', tarball, '--exclude=.git', '.'],
                   capture_output=True, timeout=300)
    win_tar = 'C:/Users/dangzihao/factory.tar.gz'
    cp = subprocess.run(['scp'] + sshc + [tarball, WINDOWS_SSH + ':' + win_tar],
                        capture_output=True, text=True, timeout=300)
    Path(tarball).unlink(missing_ok=True)
    if cp.returncode != 0:
        return False, cp.stderr[-200:]
    unpack = subprocess.run(['ssh'] + sshc + [WINDOWS_SSH,
                            'tar -xzf "%s" -C "%s"' % (win_tar, remote_dir)],
                            capture_output=True, text=True, timeout=300)
    return unpack.returncode == 0, unpack.stderr[-200:]


def _run(name, command, nodes_list=None, timeout=180):
    """在工作区副本上执行命令；统一走 nodes.exec_command（mac/windows/linux 都适用）。"""
    target = ROOT / name
    if not target.is_dir():
        raise ValueError('项目不存在：' + name)
    results = []
    for node in (nodes_list or [n['node'] for n in buildmatrix.plan('python')['native']]):
        payload = subprocess.run(['tar', '-C', str(target), '-czf', '-',
                                  '--exclude=.git', '.'], capture_output=True)
        if node == 'mac':
            import shutil
            local = Path('/tmp/factory-' + name)
            shutil.rmtree(local, ignore_errors=True)
            shutil.copytree(target, local)
            ok, err = True, ''
        elif node == 'windows':
            ok, err = _win_sync(target, name)
        else:
            sync = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', node,
                                   'rm -rf /tmp/factory-%s && mkdir -p /tmp/factory-%s && tar -xzf - -C /tmp/factory-%s' % (name, name, name)],
                                  input=payload.stdout, capture_output=True, timeout=120)
            ok, err = sync.returncode == 0, (sync.stderr or b'').decode('utf-8', 'ignore')[:300]
        if not ok:
            results.append({'node': node, 'status': 'failed', 'exit': 1, 'output': err})
            continue
        if node == 'windows':
            win_cmd = nodes.adapt_command('windows', command)
            remote = 'Set-Location "C:/Users/dangzihao/factory-%s"; %s' % (name, win_cmd)
            result = nodes.exec_command('windows', remote, timeout=timeout)
            results.append({'node': node, 'status': result['status'], 'exit': result.get('exit_code'),
                            'output': (result.get('output') or '')[-600:]})
        else:
            prefix = 'export PATH="$HOME/.local/bin:$PATH"; ' if node == 'arch' else ''
            remote = 'cd /tmp/factory-%s && %s%s' % (name, prefix, command)
            result = nodes.exec_command(node, remote, timeout=timeout)
            results.append({'node': node, 'status': result['status'], 'exit': result.get('exit_code'),
                            'output': (result.get('output') or '')[-600:]})
    return results


def collab(name, requirement, implement_ai='deepseek', review_ai='claude', timeout=240):
    """三 AI 分工：实现 → 独立审查 → 修复 → 构建测试。记录每个 AI 的真实分工。"""
    stages = []
    result = new(name, requirement, implement_ai, timeout)
    stages.append({'stage': 'implement', 'ai': implement_ai, 'ok': result['ok'],
                   'provider': result.get('provider'), 'detail': result.get('error') or 'generated'})
    if not result['ok']:
        return {'ok': False, 'name': name, 'stages': stages}
    sources = {path.name: path.read_text(encoding='utf-8')
               for path in sorted((ROOT / name).glob('*.py'))}
    review = ai_hub.new_adapter_task(review_ai,
        '请审查以下 Python 项目源码，指出真实缺陷（不要泛泛而谈）。输出 JSON：'
        '{"issues": ["..."], "files": {"文件名": "修正后的完整内容"}}；若无问题 files 为空对象。\n'
        + json.dumps(sources, ensure_ascii=False), [], mode='read-only', timeout=timeout)
    reviewed = ai_hub.run_adapter_task(review)
    files = _extract_files(reviewed.get('output') or '')
    fixed = False
    if files:
        for filename, content in files.items():
            if filename.endswith('.py'):
                (ROOT / name / filename).write_text(content, encoding='utf-8')
                fixed = True
    stages.append({'stage': 'review', 'ai': review_ai, 'ok': reviewed.get('status') == 'completed',
                   'provider': reviewed.get('provider'), 'fixed': fixed})
    tested = test(name)
    stages.append({'stage': 'test', 'passed': tested['passed'], 'total': tested['total']})
    return {'ok': tested['passed'] == tested['total'], 'name': name, 'stages': stages,
            'review_excerpt': (reviewed.get('output') or '')[:300]}


def build(name):
    rows = _run(name, 'python3 -m py_compile main.py && python3 main.py 3')
    return {'name': name, 'action': 'build',
            'passed': sum(1 for r in rows if r['status'] == 'completed'), 'total': len(rows),
            'results': rows}


def test(name):
    rows = _run(name, 'python3 test_main.py')
    return {'name': name, 'action': 'test',
            'passed': sum(1 for r in rows if r['status'] == 'completed'), 'total': len(rows),
            'results': rows}


def archive(name, version='0.1.0'):
    target = ROOT / name
    if not target.is_dir():
        raise ValueError('项目不存在：' + name)
    VAULT.mkdir(parents=True, exist_ok=True, mode=0o700)
    manifest = {}
    for path in sorted(target.rglob('*')):
        if not path.is_file() or '.git' in path.parts:
            continue
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        manifest[str(path.relative_to(target))] = digest
    commit = subprocess.run(['git', 'rev-parse', 'HEAD'], cwd=target,
                            capture_output=True, text=True).stdout.strip()
    record = {'name': name, 'version': version, 'commit': commit, 'created_at': now(),
              'files': len(manifest), 'manifest': manifest}
    out = VAULT / (name + '-' + version + '.json')
    out.write_text(json.dumps(record, ensure_ascii=False, indent=2), encoding='utf-8')
    return {'name': name, 'version': version, 'commit': commit[:12],
            'files': len(manifest), 'vault': str(out)}


def list_projects():
    ROOT.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for path in sorted(ROOT.iterdir()):
        if not path.is_dir():
            continue
        commit = subprocess.run(['git', 'rev-parse', '--short', 'HEAD'], cwd=path,
                                capture_output=True, text=True).stdout.strip()
        rows.append({'name': path.name, 'path': str(path), 'commit': commit})
    return {'projects': rows}


def vault_list():
    VAULT.mkdir(parents=True, exist_ok=True, mode=0o700)
    rows = []
    for path in sorted(VAULT.glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:20]:
        try:
            data = json.loads(path.read_text(encoding='utf-8'))
            rows.append({'name': data.get('name'), 'version': data.get('version'),
                         'commit': (data.get('commit') or '')[:12], 'files': data.get('files')})
        except (OSError, ValueError):
            continue
    return {'releases': rows}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    new_p = sub.add_parser('new')
    new_p.add_argument('--name', required=True)
    new_p.add_argument('--requirement', required=True)
    new_p.add_argument('--ai', default='claude')
    for action in ('build', 'test'):
        p = sub.add_parser(action)
        p.add_argument('--name', required=True)
    co = sub.add_parser('collab')
    co.add_argument('--name', required=True)
    co.add_argument('--requirement', required=True)
    co.add_argument('--implement-ai', default='deepseek')
    co.add_argument('--review-ai', default='claude')
    arc = sub.add_parser('archive')
    arc.add_argument('--name', required=True)
    arc.add_argument('--version', default='0.1.0')
    sub.add_parser('list')
    sub.add_parser('vault')
    a = parser.parse_args(argv)
    if a.action == 'new':
        print(json.dumps(new(a.name, a.requirement, a.ai), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'build':
        print(json.dumps(build(a.name), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'test':
        print(json.dumps(test(a.name), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'collab':
        print(json.dumps(collab(a.name, a.requirement, a.implement_ai, a.review_ai),
                         ensure_ascii=False, indent=2))
        return 0
    if a.action == 'archive':
        print(json.dumps(archive(a.name, a.version), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'list':
        print(json.dumps(list_projects(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'vault':
        print(json.dumps(vault_list(), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
