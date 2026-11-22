#!/usr/bin/env python3
"""VELTRIX 4.0 模块注册表 —— 八大模块 + Veltrix Network 的真实实现映射。

原则：不创建空白界面冒充功能。每个模块必须指向真实实现文件，并给出
ready / partial / missing 的真实状态（依据文件是否存在判断，不靠声明）。

CLI：
  modules.py list
  modules.py status <name>
"""
import argparse
import json
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent

MODULES = {
    'forge': {'name': 'Forge', 'desc': '代码生产（三 AI 适配）',
              'impl': ['ai_hub.py', 'tri_ai.py']},
    'lab': {'name': 'Lab', 'desc': '自我演进实验室',
            'impl': ['evolution.py']},
    'flow': {'name': 'Flow', 'desc': '任务编排与调度',
             'impl': ['tri_scheduler.py', 'cognitive.py', 'tri_workflow.py']},
    'search': {'name': 'Search', 'desc': '代码/知识检索',
               'impl': ['search.py']},
    'memory': {'name': 'Memory', 'desc': '项目长期记忆',
               'impl': ['memory.py']},
    'cloud': {'name': 'Cloud', 'desc': '云端资源就绪与打包',
              'impl': ['cloud.py']},
    'shield': {'name': 'Shield', 'desc': '策略、权限与审计',
               'impl': ['policy.py', 'hooks.py']},
    'os': {'name': 'OS', 'desc': '认知内核与七系统执行层',
           'impl': ['nodes.py', 'cognitive.py', 'center_bridge.py']},
    'network': {'name': 'Veltrix Network', 'desc': '私人网络与跨系统互通',
                'impl': ['center_bridge.py'], 'note': 'peer 互通在 Codex Network Center'},
}


def impl_status(files):
    if not files:
        return 'missing'
    existing = [f for f in files if (BASE / f).exists()]
    if not existing:
        return 'missing'
    return 'ready' if len(existing) == len(files) else 'partial'


def registry():
    rows = []
    for key, meta in MODULES.items():
        rows.append({'id': key, 'name': meta['name'], 'desc': meta['desc'],
                     'impl': meta['impl'], 'status': impl_status(meta['impl']),
                     **({'note': meta['note']} if meta.get('note') else {})})
    return rows


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('list')
    status_p = sub.add_parser('status')
    status_p.add_argument('name')
    a = parser.parse_args(argv)
    rows = registry()
    if a.action == 'list':
        print(json.dumps(rows, ensure_ascii=False, indent=2))
        return 0
    for row in rows:
        if row['id'] == a.name or row['name'].lower() == a.name.lower():
            print(json.dumps(row, ensure_ascii=False, indent=2))
            return 0
    raise ValueError('未知模块：' + a.name)


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
