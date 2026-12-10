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
              'impl': ['forge.py', 'ai_hub.py', 'tri_ai.py']},
    'lab': {'name': 'Lab', 'desc': '自我演进实验室',
            'impl': ['evolution.py']},
    'flow': {'name': 'Flow', 'desc': '任务编排与调度',
             'impl': ['flow.py', 'cognitive.py', 'tri_scheduler.py']},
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
    # —— V5.x 新增（UI 名称与实现文件可能不同，靠本表统一）——
    'autonomy': {'name': 'Autonomy', 'desc': '自主决策闭环（七步）', 'impl': ['autonomy.py']},
    'ops': {'name': 'Ops', 'desc': '维护计划与验证记录', 'impl': ['ops.py']},
    'infra': {'name': 'Infra', 'desc': '服务注册表、访问控制、Autopilot', 'impl': ['infra.py']},
    'phoenix': {'name': 'Phoenix', 'desc': '健康监测、备份、恢复', 'impl': ['phoenix.py']},
    'factory': {'name': 'Factory', 'desc': '软件工厂（NL→项目→构建→归档）', 'impl': ['factory.py', 'repair.py', 'parallel.py']},
    'desktop': {'name': 'Desktop', 'desc': '应用发现/启动/工作空间', 'impl': ['apps.py', 'desktop.py', 'aiops.py', 'clipboard.py']},
    'fabric': {'name': 'Fabric', 'desc': '节点能力注册表', 'impl': ['fabric.py']},
    'dataspace': {'name': 'Data Space', 'desc': '文件索引/基线/冲突检测', 'impl': ['dataspace.py']},
    'fsearch': {'name': 'Federated Search', 'desc': '本地联合搜索', 'impl': ['fsearch.py']},
    'knowledge': {'name': 'Knowledge', 'desc': '项目知识模型（含 Notion 同步）', 'impl': ['knowledge.py', 'notion.py']},
    'medcore': {'name': 'MedCore', 'desc': '中医题库接入（8902 题）', 'impl': ['medcore.py']},
    'fleet': {'name': 'Fleet', 'desc': '跨节点迁移与能力矩阵', 'impl': ['migrate.py', 'buildmatrix.py', 'compat.py']},
    'resources': {'name': 'Resources', 'desc': '资源闸门与调度决策', 'impl': ['resources.py']},
    'portal': {'name': 'Portal', 'desc': '应用门户（启动/状态/日志/停止）', 'impl': ['portal.py']},
    'veltrix': {'name': 'Veltrix', 'desc': '目标编排入口', 'impl': ['veltrix.py']},
    'goals': {'name': 'Goals', 'desc': '长期目标引擎', 'impl': ['goals.py']},
}


def resolve(label):
    """按 UI 名称或 id 找到实现文件（大小写/别名不敏感）。"""
    needle = (label or '').strip().lower()
    for key, meta in MODULES.items():
        if needle in (key.lower(), meta['name'].lower()):
            return {'id': key, 'name': meta['name'], 'impl': meta['impl'],
                    'status': impl_status(meta['impl'])}
    return {'id': None, 'name': label, 'impl': [], 'status': 'missing'}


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
    rs = sub.add_parser('resolve')
    rs.add_argument('--label', required=True)
    status_p = sub.add_parser('status')
    status_p.add_argument('name')
    a = parser.parse_args(argv)
    rows = registry()
    if a.action == 'resolve':
        print(json.dumps(resolve(a.label), ensure_ascii=False, indent=2))
        return 0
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
