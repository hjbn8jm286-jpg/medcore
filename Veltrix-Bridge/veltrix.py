#!/usr/bin/env python3
"""VELTRIX 统一入口 —— 长期目标 + 一键执行。

  veltrix.py goal add --title "..." [--milestones "a,b"]
  veltrix.py goal list
  veltrix.py goal show --id <id>
  veltrix.py goal plan --id <id>          # 目标 → Flow 任务树
  veltrix.py run "目标"                    # 委托 cognitive.auto
"""
import argparse
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import cognitive
import flow as flow_mod
import goals


def plan_goal(goal_id):
    """目标 → 任务树：每个里程碑按意图拆步骤，串成 DAG 写入 Flow。"""
    doc_goals = goals.load()
    goal = goals.find(doc_goals, goal_id)
    doc = flow_mod.load()
    created = []
    for item in goal.get('milestones', []):
        # 里程碑之间相互独立（可并行）；里程碑内步骤串行
        previous = None
        parsed = cognitive.parse_goal(item['title'])
        milestones_tasks = []
        for step in parsed['steps']:
            objective = '[' + goal['title'] + '/' + item['title'] + '] ' + step['objective']
            task = flow_mod.create(doc, objective,
                                   needs=[previous] if previous else [], priority=5)
            created.append({'task': task['id'][:8], 'milestone': item['title'],
                            'step': step['key'], 'ai': step.get('ai')})
            milestones_tasks.append(task['id'])
            previous = task['id']
        item['tasks'] = milestones_tasks
    flow_mod.save(doc)
    goals.save(doc_goals)
    return {'goal': goal['id'], 'title': goal['title'], 'tasks': created}


def goal_progress(goal_id):
    """里程碑状态联动：任务全部 COMPLETED → 里程碑 done；汇总目标进度。"""
    doc_goals = goals.load()
    goal = goals.find(doc_goals, goal_id)
    doc = flow_mod.load()
    total = done = 0
    for item in goal.get('milestones', []):
        tasks = [doc['tasks'].get(t) for t in item.get('tasks', [])]
        tasks = [t for t in tasks if t]
        if tasks and all(t['state'] == 'COMPLETED' for t in tasks):
            item['status'] = 'done'
        elif tasks and any(t['state'] in ('RUNNING', 'COMPLETED') for t in tasks):
            item['status'] = 'in_progress'
        total += len(tasks)
        done += sum(1 for t in tasks if t['state'] == 'COMPLETED')
    percent = round(done / total * 100) if total else 0
    if total and done == total:
        goal['status'] = 'done'
    goals.save(doc_goals)
    return {'goal': goal['id'], 'title': goal['title'], 'status': goal['status'],
            'progress': percent, 'done': done, 'total': total,
            'milestones': [{'id': m['id'], 'title': m['title'], 'status': m['status']}
                           for m in goal['milestones']]}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    goal_p = sub.add_parser('goal')
    goal_sub = goal_p.add_subparsers(dest='goal_action', required=True)
    add_p = goal_sub.add_parser('add')
    add_p.add_argument('--title', required=True)
    add_p.add_argument('--milestones', default='')
    list_p = goal_sub.add_parser('list')
    list_p.add_argument('--with-progress', action='store_true')
    show_p = goal_sub.add_parser('show')
    show_p.add_argument('--id', required=True)
    plan_p = goal_sub.add_parser('plan')
    plan_p.add_argument('--id', required=True)
    prog = goal_sub.add_parser('progress')
    prog.add_argument('--id', required=True)
    run_p = sub.add_parser('run')
    run_p.add_argument('goal')
    run_p.add_argument('--timeout', type=int, default=300)
    a = parser.parse_args(argv)

    if a.action == 'run':
        print(json.dumps(cognitive.auto(a.goal, a.timeout), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'goal':
        if a.goal_action == 'add':
            items = [m.strip() for m in a.milestones.split(',') if m.strip()]
            goal = goals.add(a.title, 'veltrix', items)
            print(json.dumps({'id': goal['id'], 'title': goal['title'],
                              'milestones': len(goal['milestones'])}, ensure_ascii=False))
            return 0
        if a.goal_action == 'list':
            doc = goals.load()
            rows = []
            for g in doc['goals'].values():
                row = {'id': g['id'][:8], 'title': g['title'], 'status': g['status'],
                       'milestones': len(g.get('milestones', []))}
                if a.with_progress:
                    try:
                        row['progress'] = goal_progress(g['id'])['progress']
                    except (OSError, ValueError):
                        row['progress'] = None
                rows.append(row)
            print(json.dumps({'goals': rows}, ensure_ascii=False, indent=2))
            return 0
        if a.goal_action == 'show':
            print(json.dumps(goals.find(goals.load(), a.id), ensure_ascii=False, indent=2))
            return 0
        if a.goal_action == 'plan':
            print(json.dumps(plan_goal(a.id), ensure_ascii=False, indent=2))
            return 0
        if a.goal_action == 'progress':
            print(json.dumps(goal_progress(a.id), ensure_ascii=False, indent=2))
            return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
