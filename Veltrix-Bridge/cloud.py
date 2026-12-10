#!/usr/bin/env python3
"""VELTRIX Cloud —— 多提供商就绪检查、真实探测与任务路由。

提供商：openai / anthropic / deepseek / gemini / api123（自定义中转）
就绪判定：环境变量 或 DSH 凭据库；探测：真实 HTTP 请求，不伪造可用性。

CLI：
  cloud.py status
  cloud.py route --task "独立审查代码"
  cloud.py probe --provider api123
  cloud.py package --project <dir> --out <zip>
"""
import argparse
import json
import os
import re
import subprocess
import sys
import zipfile
from pathlib import Path

CRED_FILE = Path.home() / '.dsh' / '.credentials.yaml'
SKIP = {'.git', 'node_modules', '__pycache__', '.build', '.swiftpm'}

PROVIDERS = {
    'openai': {'env': ['OPENAI_API_KEY'], 'kind': 'openai', 'strength': ['通用', '代码']},
    'anthropic': {'env': ['ANTHROPIC_API_KEY'], 'kind': 'anthropic', 'strength': ['审查', '分析', '长文本']},
    'deepseek': {'env': ['DEEPSEEK_API_KEY'], 'kind': 'deepseek', 'strength': ['开发', '分析', '成本低']},
    'gemini': {'env': ['GEMINI_API_KEY', 'GOOGLE_API_KEY'], 'kind': 'gemini', 'strength': ['多模态', '长上下文']},
    'api123': {'env': ['ANTHROPIC_BASE_URL'], 'kind': 'relay', 'base': 'https://api123.top',
               'strength': ['中转', 'Claude 兼容']},
    'api123-2': {'env': ['ANTHROPIC_BASE_URL_2'], 'kind': 'relay-backup',
                 'strength': ['备用中转', 'Claude 兼容']},
}


def credential_refs():
    refs = set()
    if CRED_FILE.is_file():
        for line in CRED_FILE.read_text(encoding='utf-8').splitlines():
            match = re.match(r'^\s+([A-Za-z0-9_]+):\s*\S', line)
            if match:
                refs.add(match.group(1))
    return refs


def ready(name):
    meta = PROVIDERS[name]
    refs = credential_refs()
    env = [key for key in meta['env'] if os.environ.get(key)]
    store = [key for key in meta['env'] if key in refs]
    return {'provider': name, 'kind': meta['kind'], 'configured': bool(env or store),
            'env_present': env, 'store_present': store,
            'note': '' if (env or store) else '未发现凭据；不伪造可用性'}


def status():
    return {'providers': [ready(name) for name in PROVIDERS],
            'note': '就绪检查与打包；不做未授权的云端调用。'}


def route(task):
    """按任务类型给就绪提供商排序（未就绪的不进前列）。"""
    text = (task or '').lower()
    prefer = []
    if any(w in text for w in ('审查', '评审', 'review', '分析', '评估')):
        prefer = ['anthropic', 'api123', 'deepseek', 'openai', 'gemini']
    elif any(w in text for w in ('开发', '实现', '修复', '代码', 'develop', 'fix')):
        prefer = ['deepseek', 'openai', 'anthropic', 'api123', 'gemini']
    elif any(w in text for w in ('多模态', '图片', '图像', 'vision')):
        prefer = ['gemini', 'openai', 'anthropic', 'deepseek', 'api123']
    else:
        prefer = ['deepseek', 'openai', 'anthropic', 'api123', 'gemini']
    rows = []
    for name in prefer:
        info = ready(name)
        info['strength'] = PROVIDERS[name]['strength']
        rows.append(info)
    return {'task': task, 'ordered': rows,
            'primary': next((r['provider'] for r in rows if r['configured']), None)}


def probe(name):
    """真实探测：带凭据请求各提供商的模型列表端点。"""
    if name == 'api123':
        base = os.environ.get('ANTHROPIC_BASE_URL') or _cred('ANTHROPIC_BASE_URL') or PROVIDERS[name].get('base')
        url = base.rstrip('/') + '/v1/messages'
        key = _cred('ANTHROPIC_API_KEY')
        relay_mode = True
    elif name == 'openai':
        url, key = 'https://api.openai.com/v1/models', _cred('OPENAI_API_KEY')
    elif name == 'anthropic':
        url, key = 'https://api.anthropic.com/v1/models', _cred('ANTHROPIC_API_KEY')
    elif name == 'deepseek':
        url, key = 'https://api.deepseek.com/v1/models', _cred('DEEPSEEK_API_KEY')
    elif name == 'gemini':
        url, key = 'https://generativelanguage.googleapis.com/v1beta/models', _cred('GEMINI_API_KEY')
    else:
        raise ValueError('未知提供商：' + name)
    if not key:
        return {'provider': name, 'reachable': False, 'status': None, 'note': '无凭据'}
    try:
        if 'relay_mode' in dir() or (name == 'api123'):
            import json as _json
            model = _cred('ANTHROPIC_MODEL') or 'claude-sonnet-4-20250514'
            payload = _json.dumps({'model': model, 'max_tokens': 8,
                                   'messages': [{'role': 'user', 'content': 'ping'}]})
            result = subprocess.run(['curl', '-s', '-o', '/dev/null', '-w', '%{http_code}',
                                     '--max-time', '20', '-X', 'POST', url,
                                     '-H', 'x-api-key: ' + key,
                                     '-H', 'anthropic-version: 2023-06-01',
                                     '-H', 'content-type: application/json',
                                     '-d', payload], capture_output=True, text=True)
        else:
            result = subprocess.run(['curl', '-s', '-o', '/dev/null', '-w', '%{http_code}',
                                 '--max-time', '12', '-H', 'Authorization: Bearer ' + key, url],
                                capture_output=True, text=True, timeout=20)
        code = result.stdout.strip()
        return {'provider': name, 'reachable': code == '200', 'status': code,
                'note': '200=可用；401/403=凭据无效；其他=网络或路径问题'}
    except (OSError, subprocess.SubprocessError):
        return {'provider': name, 'reachable': False, 'status': None, 'note': '网络错误'}


def _cred(name):
    if os.environ.get(name):
        return os.environ[name]
    if CRED_FILE.is_file():
        match = re.search(r'^\s+' + name + r':\s*(\S+)', CRED_FILE.read_text(encoding='utf-8'), re.M)
        if not match:
            return None
        value = match.group(1).strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ('"', "'"):
            value = value[1:-1]
        return value
    return None


def package(project, out):
    source = Path(project).resolve()
    if not source.is_dir():
        raise ValueError('项目目录不存在：' + str(source))
    target = Path(out)
    target.parent.mkdir(parents=True, exist_ok=True)
    count = 0
    with zipfile.ZipFile(target, 'w', zipfile.ZIP_DEFLATED) as archive:
        for path in source.rglob('*'):
            if not path.is_file() or any(part in SKIP for part in path.parts):
                continue
            archive.write(path, path.relative_to(source))
            count += 1
    return {'project': str(source), 'out': str(target), 'files': count,
            'size': target.stat().st_size}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('status')
    route_p = sub.add_parser('route')
    route_p.add_argument('--task', required=True)
    probe_p = sub.add_parser('probe')
    probe_p.add_argument('--provider', required=True)
    pack = sub.add_parser('package')
    pack.add_argument('--project', required=True)
    pack.add_argument('--out', required=True)
    a = parser.parse_args(argv)

    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'route':
        print(json.dumps(route(a.task), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'probe':
        print(json.dumps(probe(a.provider), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'package':
        print(json.dumps(package(a.project, a.out), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
