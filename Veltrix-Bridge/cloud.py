#!/usr/bin/env python3
"""VELTRIX Cloud —— 云端资源就绪检查与打包（不伪造云端调用）。

只做两件真实的事：
  1. status  —— 检查已知云端/模型提供商的凭据是否就绪（env + DSH 凭据存储）
  2. package —— 把项目打成 zip，供用户自行上传到已授权的云端

不做任何未授权的云端调用，也不把「有凭据」冒充成「云端可用」。

CLI：
  cloud.py status
  cloud.py package --project <dir> --out <zip>
"""
import argparse
import json
import os
import re
import sys
import zipfile
from pathlib import Path

CRED_FILE = Path.home() / '.dsh' / '.credentials.yaml'
PROVIDERS = {
    'aws': ['AWS_ACCESS_KEY_ID', 'AWS_PROFILE', 'AWS_BEARER_TOKEN_BEDROCK'],
    'anthropic': ['ANTHROPIC_API_KEY'],
    'deepseek': ['DEEPSEEK_API_KEY'],
    'openai': ['OPENAI_API_KEY'],
    'google': ['GEMINI_API_KEY', 'GOOGLE_CLOUD_API_KEY'],
}
SKIP = {'.git', 'node_modules', '__pycache__', '.build', '.swiftpm'}


def credential_refs():
    refs = set()
    if CRED_FILE.is_file():
        for line in CRED_FILE.read_text(encoding='utf-8').splitlines():
            match = re.match(r'^\s+([A-Za-z0-9_]+):\s*\S', line)
            if match:
                refs.add(match.group(1))
    return refs


def status():
    refs = credential_refs()
    rows = []
    for provider, envs in PROVIDERS.items():
        present = [env for env in envs if os.environ.get(env)]
        stored = [env for env in envs if env in refs]
        rows.append({'provider': provider,
                     'configured': bool(present or stored),
                     'env_present': present,
                     'store_present': stored,
                     'note': '' if (present or stored) else '未发现凭据；云端调用需用户配置与授权'})
    return {'providers': rows,
            'note': '本模块只做就绪检查与打包，不做未授权的云端调用。'}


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
    pack = sub.add_parser('package')
    pack.add_argument('--project', required=True)
    pack.add_argument('--out', required=True)
    a = parser.parse_args(argv)
    if a.action == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'package':
        print(json.dumps(package(a.project, a.out), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
