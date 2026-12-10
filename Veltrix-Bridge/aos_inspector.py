#!/usr/bin/env python3
"""VELTRIX Inspector —— 独立验收：禁止「AI 声称完成」= 已验收。

验收等级（递增）：claimed → compiled → ran → tested → accepted → released
每级必须附带可核验证据路径；缺失则 fail。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STORE = ROOT / 'aos' / 'inspector'


LEVELS = ('claimed', 'compiled', 'ran', 'tested', 'accepted', 'released')


def now():
    return datetime.now(timezone.utc).isoformat()


def _sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open('rb') as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def evaluate(task_id: str, claimed_level: str, evidence: dict,
             executor: str = 'unknown') -> dict:
    """evidence 键：compile_log / test_log / run_log / screenshot / artifact / git_commit / checksum_file"""
    if claimed_level not in LEVELS:
        raise ValueError('未知验收等级：' + claimed_level)
    required = {
        'claimed': [],
        'compiled': ['compile_log'],
        'ran': ['compile_log', 'run_log'],
        'tested': ['compile_log', 'test_log'],
        'accepted': ['compile_log', 'test_log', 'artifact'],
        'released': ['compile_log', 'test_log', 'artifact', 'git_commit'],
    }[claimed_level]

    checks = []
    ok = True
    for key in required:
        path = evidence.get(key)
        item = {'key': key, 'path': path, 'exists': False, 'sha256': None}
        if not path:
            item['error'] = '缺失证据'
            ok = False
        else:
            p = Path(path)
            if p.is_file() and not p.is_symlink():
                item['exists'] = True
                item['sha256'] = _sha(p)
                item['size'] = p.stat().st_size
            else:
                item['error'] = '文件不存在或为符号链接'
                ok = False
        checks.append(item)

    # 执行者不得自批 accepted/released
    if claimed_level in ('accepted', 'released') and executor and executor != 'inspector':
        # 调用方若传入 executor=自己，降级
        if executor not in ('inspector', 'user', 'grok-review'):
            ok = False
            checks.append({'key': 'independence', 'error': '验收人不能是任务执行者本人',
                           'executor': executor})

    verdict = {
        'id': uuid.uuid4().hex,
        'task_id': task_id,
        'claimed_level': claimed_level,
        'verdict': 'pass' if ok else 'fail',
        'achieved_level': claimed_level if ok else _max_achieved(checks, claimed_level),
        'checks': checks,
        'executor': executor,
        'at': now(),
        'note': '模拟环境测试不得冒充真实设备；部分测试不得冒充全量',
    }
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = STORE / (verdict['id'] + '.json')
    path.write_text(json.dumps(verdict, ensure_ascii=False, indent=2), encoding='utf-8')
    (STORE / 'LATEST.json').write_text(json.dumps(verdict, ensure_ascii=False, indent=2), encoding='utf-8')
    return verdict


def _max_achieved(checks, claimed):
    # 粗略：有 compile → compiled；有 test → tested 等
    have = {c['key'] for c in checks if c.get('exists')}
    if 'artifact' in have and 'test_log' in have and 'compile_log' in have and 'git_commit' in have:
        return 'released' if claimed == 'released' else 'accepted'
    if 'test_log' in have and 'compile_log' in have:
        return 'tested'
    if 'run_log' in have and 'compile_log' in have:
        return 'ran'
    if 'compile_log' in have:
        return 'compiled'
    return 'claimed'


def main(argv=None):
    parser = argparse.ArgumentParser(description='AOS Inspector')
    sub = parser.add_subparsers(dest='action', required=True)
    e = sub.add_parser('evaluate')
    e.add_argument('--task-id', required=True)
    e.add_argument('--level', choices=LEVELS, required=True)
    e.add_argument('--executor', default='unknown')
    e.add_argument('--compile-log')
    e.add_argument('--test-log')
    e.add_argument('--run-log')
    e.add_argument('--artifact')
    e.add_argument('--git-commit')
    e.add_argument('--screenshot')
    sub.add_parser('levels')
    a = parser.parse_args(argv)
    if a.action == 'levels':
        print(json.dumps({'levels': LEVELS}, ensure_ascii=False, indent=2))
        return
    evidence = {k: getattr(a, k.replace('-', '_'), None)
                for k in ('compile_log', 'test_log', 'run_log', 'artifact', 'git_commit', 'screenshot')}
    evidence = {k: v for k, v in evidence.items() if v}
    print(json.dumps(evaluate(a.task_id, a.level, evidence, a.executor),
                     ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
