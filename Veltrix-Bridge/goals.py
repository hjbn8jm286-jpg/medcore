#!/usr/bin/env python3
"""VELTRIX Goals —— 长期目标管理（目标 → 里程碑 → 任务）。

存储：~/Veltrix-Workspace/goals/goals.json
状态：active / paused / done / archived
CLI：
  goals.py add --title "..." [--project P] [--milestones "a,b"]
  goals.py list
  goals.py show --id <id>
  goals.py milestone --id <goal> --title "..." 
  goals.py status --id <id> --status active|paused|done|archived
"""
import argparse
import json
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

STORE = Path.home() / 'Veltrix-Workspace' / 'goals' / 'goals.json'
STATUSES = ('active', 'paused', 'done', 'archived')


def now():
    return datetime.now(timezone.utc).isoformat()


def load():
    if STORE.is_file():
        try:
            return json.loads(STORE.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    return {'goals': {}, 'updated_at': None}


def save(doc):
    doc['updated_at'] = now()
    STORE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = STORE.with_name(STORE.name + '.' + uuid.uuid4().hex + '.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')
    tmp.replace(STORE)


def add(title, project='veltrix', milestones=None, outcome='', acceptance=None,
        priority=5, scope=None, budget=None, deps=None, plan=None):
    doc = load()
    goal_id = uuid.uuid4().hex
    items = []
    for text in (milestones or []):
        items.append({'id': uuid.uuid4().hex[:8], 'title': text, 'status': 'pending',
                      'tasks': [], 'created_at': now()})
    doc['goals'][goal_id] = {
        'id': goal_id, 'title': title, 'project': project, 'status': 'active',
        'created_at': now(), 'milestones': items, 'history': [],
        'outcome': outcome,
        'acceptance': acceptance or [],
        'priority': int(priority),
        'scope': scope or {'auto': ['read_only'], 'confirm': ['system_change']},
        'budget': budget or {'max_tasks': 20, 'max_minutes': 120},
        'deps': deps or [],
        'plan': plan or [],
        'paused_reason': '',
    }
    save(doc)
    return doc['goals'][goal_id]


def set_status(goal_id, status, reason=''):
    doc = load()
    goal = find(doc, goal_id)
    goal['status'] = status
    goal['paused_reason'] = reason if status == 'paused' else ''
    goal.setdefault('history', []).append({'at': now(), 'to': status, 'reason': reason})
    save(doc)
    return {'id': goal['id'][:8], 'status': status, 'reason': reason}


def find(doc, goal_id):
    if goal_id in doc['goals']:
        return doc['goals'][goal_id]
    matches = [g for gid, g in doc['goals'].items() if gid.startswith(goal_id)]
    if len(matches) == 1:
        return matches[0]
    if not matches:
        raise ValueError('目标不存在：' + goal_id)
    raise ValueError('目标前缀不唯一：' + goal_id)


def milestone(goal, title):
    item = {'id': uuid.uuid4().hex[:8], 'title': title, 'status': 'pending',
            'tasks': [], 'created_at': now()}
    goal.setdefault('milestones', []).append(item)
    return item


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    add_p = sub.add_parser('add')
    add_p.add_argument('--title', required=True)
    add_p.add_argument('--project', default='veltrix')
    add_p.add_argument('--milestones', default='')
    add_p.add_argument('--outcome', default='')
    add_p.add_argument('--acceptance', default='')
    add_p.add_argument('--priority', type=int, default=5)
    sub.add_parser('list')
    show_p = sub.add_parser('show')
    show_p.add_argument('--id', required=True)
    ms = sub.add_parser('milestone')
    ms.add_argument('--id', required=True)
    ms.add_argument('--title', required=True)
    st = sub.add_parser('status')
    st.add_argument('--id', required=True)
    st.add_argument('--status', required=True, choices=STATUSES)
    st.add_argument('--reason', default='')
    pz = sub.add_parser('pause')
    pz.add_argument('--id', required=True)
    pz.add_argument('--reason', default='用户暂停')
    rs = sub.add_parser('resume')
    rs.add_argument('--id', required=True)
    a = parser.parse_args(argv)

    if a.action in ('pause', 'resume'):
        result = set_status(a.id, 'paused' if a.action == 'pause' else 'active',
                            getattr(a, 'reason', '') if a.action == 'pause' else '')
        print(json.dumps(result, ensure_ascii=False))
        return 0
    doc = load()
    if a.action == 'add':
        items = [m.strip() for m in a.milestones.split(',') if m.strip()]
        goal = add(a.title, a.project, items, outcome=a.outcome,
                   acceptance=[x.strip() for x in a.acceptance.split(';') if x.strip()],
                   priority=a.priority)
        print(json.dumps({'id': goal['id'], 'title': goal['title'],
                          'milestones': [m['title'] for m in goal['milestones']]},
                         ensure_ascii=False))
        return 0
    if a.action == 'list':
        rows = [{'id': g['id'][:8], 'title': g['title'], 'status': g['status'],
                 'milestones': len(g.get('milestones', []))} for g in doc['goals'].values()]
        print(json.dumps({'goals': rows}, ensure_ascii=False, indent=2))
        return 0
    if a.action == 'show':
        print(json.dumps(find(doc, a.id), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'milestone':
        goal = find(doc, a.id)
        item = milestone(goal, a.title)
        save(doc)
        print(json.dumps({'goal': goal['id'][:8], 'milestone': item['id'], 'title': item['title']},
                         ensure_ascii=False))
        return 0
    if a.action == 'status':
        goal = find(doc, a.id)
        goal['status'] = a.status
        goal['history'].append({'at': now(), 'status': a.status})
        save(doc)
        print(json.dumps({'id': goal['id'][:8], 'status': goal['status']}, ensure_ascii=False))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
