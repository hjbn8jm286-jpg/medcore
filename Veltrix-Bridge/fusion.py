#!/usr/bin/env python3
"""VELTRIX Fusion —— 经 Flow + Shield 的跨系统调度与三 AI 联动。

  fusion.py dispatch --type python --command "python3 -V"
  fusion.py review --compat <id>       # 用 DeepSeek 分析兼容性报告
  fusion.py report                     # 汇总最近的调度记录
"""
import argparse
import json
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import ai_hub
import buildmatrix
import compat
import flow
import memory
import nodes


def dispatch(project_type, command, timeout=120):
    """为每个原生节点建 Flow 任务 → Shield 闸门 → 真实执行 → Memory 记录。"""
    matrix = buildmatrix.plan(project_type)
    doc = flow.load()
    rows = []
    for item in matrix['native']:
        node = item['node']
        objective = '只读诊断：在 ' + node + ' 执行：' + command
        task = flow.create(doc, objective, priority=5)
        flow.save(doc)
        verdict = flow.gate(doc, task['id'])
        flow.save(doc)
        if not verdict['allowed']:
            rows.append({'node': node, 'state': doc['tasks'][task['id']]['state'],
                         'status': 'blocked', 'tier': verdict['tier']})
            continue
        try:
            result = nodes.exec_command(node, command, timeout=timeout)
            output = (result.get('output') or '')[:600]
            status = 'completed' if result['status'] == 'completed' else 'failed'
        except (OSError, ValueError) as exc:
            output = str(exc)[:300]
            status = 'failed'
        flow.record(doc, task['id'], output, status)
        flow.save(doc)
        rows.append({'node': node, 'state': doc['tasks'][task['id']]['state'],
                     'status': status, 'tier': verdict['tier'],
                     'output': output[-200:]})
    passed = sum(1 for row in rows if row['status'] == 'completed')
    try:
        memory.add('progress', 'Fusion 调度：' + command + ' → ' + str(passed) + '/' + str(len(rows)) + ' 成功',
                   project='veltrix', source='system')
    except (OSError, ValueError):
        pass
    return {'command': command, 'project_type': project_type,
            'passed': passed, 'total': len(rows), 'results': rows}


def review(compat_id, ai='deepseek', timeout=180):
    """三 AI 联动：用 AI 分析兼容性报告（真实调用，不伪造）。"""
    report = compat.load(compat_id)
    summary = json.dumps({'command': report.get('command'),
                          'success_rate': report.get('success_rate'),
                          'results': [{'node': r['node'], 'status': r['status'],
                                       'error_class': r.get('error_class')} for r in report.get('results', [])]},
                         ensure_ascii=False)
    prompt = ('以下是 VELTRIX 七系统跨节点执行的真实结果，请用中文给出简短分析：\n'
              '1) 哪些节点失败 2) 失败原因分类 3) 修复建议。\n结果：' + summary)
    task = ai_hub.new_adapter_task(ai, prompt, [], mode='read-only', timeout=timeout)
    result = ai_hub.run_adapter_task(task)
    return {'compat': compat_id, 'provider': result.get('provider'), 'status': result.get('status'),
            'analysis': (result.get('output') or '')[:1500], 'error': result.get('error')}


def report():
    """汇总最近调度：从 Flow 里找「在 … 执行：」的任务。"""
    doc = flow.load()
    rows = []
    for task in doc['tasks'].values():
        if task['objective'].startswith('在 ') and ' 执行：' in task['objective']:
            rows.append({'id': task['id'][:8], 'state': task['state'],
                         'objective': task['objective'][:60]})
    rows.sort(key=lambda row: row['id'])
    done = sum(1 for row in rows if row['state'] == 'COMPLETED')
    return {'tasks': rows[-20:], 'completed': done, 'total': len(rows)}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    disp = sub.add_parser('dispatch')
    disp.add_argument('--type', required=True, choices=list(buildmatrix.TOOL_FOR))
    disp.add_argument('--command', required=True)
    disp.add_argument('--timeout', type=int, default=120)
    rev = sub.add_parser('review')
    rev.add_argument('--compat', required=True)
    rev.add_argument('--ai', default='deepseek')
    sub.add_parser('report')
    a = parser.parse_args(argv)

    if a.action == 'dispatch':
        print(json.dumps(dispatch(a.type, a.command, a.timeout), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'review':
        print(json.dumps(review(a.compat, a.ai), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'report':
        print(json.dumps(report(), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
