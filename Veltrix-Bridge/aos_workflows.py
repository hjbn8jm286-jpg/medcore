#!/usr/bin/env python3
"""夜行 E5 · 可复用工作流：生成 → staging 测试 → 通过后才进 auto。

禁止把未经验证的临时 AI 操作直接固化为永久自动化。
不修改 HARD_RISK / 审批机制。
"""
from __future__ import annotations

import json
import re
import shutil
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
WF_ROOT = ROOT / 'aos' / 'workflows'
STAGING = WF_ROOT / 'staging'
AUTO = WF_ROOT / 'auto'
RECEIPTS = ROOT / 'aos' / 'receipts' / 'workflows'

# 模板库（结构化定义；执行仍走 Goal Engine，不另起队列）
TEMPLATES = {
    'infra_health': {
        'title': '基础设施健康检查工作流',
        'domains': ['infra'],
        'objective_template': '只读巡检节点资源池与 Debian 可达性（含 Windows L2 降级）',
        'risk': 'low',
        'budget': {'max_seconds': 180, 'max_ai': 0, 'prefer_domain_pack': True},
        'acceptance': ['domain_pack.infra.ok 或 debian_reachable', 'receipt 存在'],
        'failure': {'retry': 0, 'migrate_node': True, 'escalate': 'record_fingerprint'},
        'rollback': '无状态变更；仅只读',
    },
    'dev_py_compile': {
        'title': '研发自检编译工作流',
        'domains': ['dev'],
        'objective_template': '编译检查 Goal Engine 相关 python 模块（只读 py_compile）',
        'risk': 'low',
        'budget': {'max_seconds': 120, 'max_ai': 0, 'prefer_domain_pack': True},
        'acceptance': ['domain_pack.dev.ok 或 py_compile 全过'],
        'failure': {'retry': 0, 'migrate_node': False, 'escalate': 'report'},
        'rollback': '无产物写入生产',
    },
    'backup_verify': {
        'title': '数据备份验证工作流',
        'domains': ['infra'],
        'objective_template': '只读验证 daily 备份完整性（phoenix verify，不删除）',
        'risk': 'low',
        'budget': {'max_seconds': 300, 'max_ai': 0},
        'acceptance': ['verify.ok 或明确列出 corrupt/missing'],
        'failure': {'retry': 1, 'migrate_node': False, 'escalate': 'alert'},
        'rollback': '不改备份集',
    },
    'medcore_qa_probe': {
        'title': '教材题库隔离 QA 检查工作流',
        'domains': ['medcore'],
        'objective_template': 'MedCore 隔离 QA 只读巡检',
        'risk': 'low',
        'budget': {'max_seconds': 180, 'max_ai': 0, 'prefer_domain_pack': True},
        'acceptance': ['qa_bundle_exists 或 hub 版本对照；日常 app 未由引擎打开'],
        'failure': {'retry': 0, 'migrate_node': True, 'escalate': 'record'},
        'rollback': '不启动日常 MedCore',
    },
    'cross_build_check': {
        'title': '跨平台构建检查工作流',
        'domains': ['infra', 'dev'],
        'objective_template': '同时巡检节点资源与编译检查 Bridge 代码',
        'risk': 'low',
        'budget': {'max_seconds': 240, 'max_ai': 1},
        'acceptance': ['infra+dev domain_pack 或对应步骤完成'],
        'failure': {'retry': 0, 'migrate_node': True, 'escalate': 'experience'},
        'rollback': '只读为主',
    },
}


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


def _schema(wf: dict) -> dict:
    """保证工作流字段齐全。"""
    return {
        'schema': 'veltrix.aos.workflow/v1',
        'id': wf.get('id') or uuid.uuid4().hex[:16],
        'title': wf.get('title') or 'untitled',
        'template': wf.get('template'),
        'status': wf.get('status') or 'staging',  # staging | tested | auto | rejected
        'created_at': wf.get('created_at') or now(),
        'updated_at': now(),
        'inputs': wf.get('inputs') or {
            'objective': 'string',
            'optional_params': {},
        },
        'steps': wf.get('steps') or [
            {'id': 's1', 'action': 'aos_goal.submit', 'depends_on': [],
             'objective_from': 'inputs.objective'},
        ],
        'depends_on': wf.get('depends_on') or [],
        'conditions': wf.get('conditions') or {
            'gate.allow_new_tasks': True,
            'risk_in': ['low', 'medium'],
        },
        'risk': wf.get('risk') or 'low',
        'budget': wf.get('budget') or {'max_seconds': 180},
        'acceptance': wf.get('acceptance') or [],
        'failure': wf.get('failure') or {'retry': 0},
        'rollback': wf.get('rollback') or 'noop',
        'domains': wf.get('domains') or ['general'],
        'objective_template': wf.get('objective_template') or '',
        'tests': wf.get('tests') or [],
        'promoted_at': wf.get('promoted_at'),
        'source': wf.get('source') or 'template',
        'evidence_goals': wf.get('evidence_goals') or [],
    }


def create_from_template(template_id: str, *, params: dict | None = None) -> dict:
    if template_id not in TEMPLATES:
        raise ValueError('未知模板：' + template_id)
    base = dict(TEMPLATES[template_id])
    params = params or {}
    obj = base['objective_template']
    for k, v in params.items():
        obj = obj.replace('{%s}' % k, str(v))
    wf = _schema({
        **base,
        'template': template_id,
        'status': 'staging',
        'inputs': {'objective': obj, 'optional_params': params},
        'objective_template': obj,
        'steps': [
            {'id': 'submit', 'action': 'aos_goal.submit', 'depends_on': [],
             'auto_run': True, 'enqueue': False},
            {'id': 'accept', 'action': 'check_acceptance', 'depends_on': ['submit']},
        ],
        'source': 'template:' + template_id,
    })
    path = STAGING / (wf['id'] + '.json')
    _write(path, wf)
    wf['path'] = str(path)
    return wf


def draft_from_experience(min_ok: int = 2) -> list[dict]:
    """从经验库成功条目生成 staging 草稿（未测试，不可 auto）。"""
    import aos_experience
    store = aos_experience.snapshot()
    # 直接读完整 store 以取 success 列表
    from pathlib import Path as P
    raw_path = P.home() / 'Veltrix-Workspace' / 'aos' / 'experience' / 'store.json'
    success = []
    if raw_path.is_file():
        try:
            success = json.loads(raw_path.read_text(encoding='utf-8')).get('success') or []
        except (OSError, ValueError):
            success = []
    # 按 objective_key 聚合
    groups = {}
    for row in success:
        key = row.get('objective_key') or row.get('objective') or ''
        groups.setdefault(key, []).append(row)
    created = []
    for key, rows in groups.items():
        if len(rows) < min_ok:
            continue
        last = rows[-1]
        # 匹配模板
        tmpl = None
        obj = last.get('objective') or key
        if re.search(r'巡检|Debian|资源', obj, re.I):
            tmpl = 'infra_health'
        elif re.search(r'编译|py_compile', obj, re.I):
            tmpl = 'dev_py_compile'
        elif re.search(r'MedCore|隔离\s*QA', obj, re.I):
            tmpl = 'medcore_qa_probe'
        elif re.search(r'同时|跨', obj, re.I):
            tmpl = 'cross_build_check'
        if not tmpl:
            continue
        wf = create_from_template(tmpl)
        wf['source'] = 'experience:' + ','.join(r.get('id') for r in rows[-3:])
        wf['evidence_goals'] = [r.get('goal_id') for r in rows if r.get('goal_id')]
        wf['inputs']['objective'] = obj
        wf['objective_template'] = obj
        wf['status'] = 'staging'
        _write(STAGING / (wf['id'] + '.json'), wf)
        created.append(wf)
    return created


def load_workflow(wf_id: str) -> dict:
    for root in (AUTO, STAGING):
        path = root / (wf_id + '.json')
        if path.is_file():
            doc = json.loads(path.read_text(encoding='utf-8'))
            doc['path'] = str(path)
            return doc
    matches = list(STAGING.glob(wf_id + '*.json')) + list(AUTO.glob(wf_id + '*.json'))
    if len(matches) == 1:
        doc = json.loads(matches[0].read_text(encoding='utf-8'))
        doc['path'] = str(matches[0])
        return doc
    raise ValueError('工作流不存在：' + wf_id)


def test_workflow(wf_id: str) -> dict:
    """真实跑一遍 Goal Engine；通过才标 tested（仍不进 auto）。"""
    import aos_goal
    import resources
    wf = load_workflow(wf_id)
    if wf.get('status') == 'auto':
        return {'ok': False, 'error': '已在 auto；请用 run_auto', 'workflow': wf}
    gate = resources.gate()
    if not gate.get('allow_new_tasks', True):
        return {'ok': False, 'error': 'gate 禁止新任务', 'gate': gate}
    # 风险条件
    risk = wf.get('risk') or 'low'
    if risk not in (wf.get('conditions') or {}).get('risk_in', ['low', 'medium']):
        return {'ok': False, 'error': 'risk_not_allowed'}
    objective = (wf.get('inputs') or {}).get('objective') or wf.get('objective_template')
    if not objective:
        return {'ok': False, 'error': 'missing_objective'}
    started = now()
    result = aos_goal.submit(objective, enqueue=False, auto_run=True)
    passed = bool(result.get('ok')) and result.get('status') == 'completed'
    test_row = {
        'at': started,
        'finished_at': now(),
        'passed': passed,
        'goal_id': result.get('goal_id'),
        'status': result.get('status'),
        'experience': result.get('experience'),
        'error': result.get('error'),
    }
    wf.setdefault('tests', []).append(test_row)
    wf['updated_at'] = now()
    if passed:
        wf['status'] = 'tested'
        wf['last_test_goal'] = result.get('goal_id')
    else:
        wf['status'] = 'staging'
        wf['last_test_error'] = result.get('error') or result.get('status')
    # 写回 staging
    path = Path(wf.get('path') or (STAGING / (wf['id'] + '.json')))
    if path.parent.resolve() == AUTO.resolve():
        path = STAGING / (wf['id'] + '.json')
    wf['path'] = str(path)
    _write(path, {k: v for k, v in wf.items() if k != 'path'})
    RECEIPTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    _write(RECEIPTS / ('test-%s.json' % wf['id']), {
        'workflow_id': wf['id'], 'test': test_row, 'status': wf['status'],
    })
    return {'ok': passed, 'workflow_id': wf['id'], 'status': wf['status'], 'test': test_row}


def promote(wf_id: str) -> dict:
    """仅 tested → auto；未测试拒绝。"""
    wf = load_workflow(wf_id)
    if wf.get('status') != 'tested':
        return {'ok': False, 'error': '必须先 test 通过（status=tested）', 'status': wf.get('status')}
    if not wf.get('tests') or not any(t.get('passed') for t in wf.get('tests') or []):
        return {'ok': False, 'error': '无通过测试证据'}
    wf['status'] = 'auto'
    wf['promoted_at'] = now()
    dest = AUTO / (wf['id'] + '.json')
    _write(dest, {k: v for k, v in wf.items() if k != 'path'})
    # 从 staging 移除（若在）
    src = STAGING / (wf['id'] + '.json')
    if src.is_file() and src.resolve() != dest.resolve():
        src.unlink()
    return {'ok': True, 'workflow_id': wf['id'], 'path': str(dest), 'status': 'auto'}


def run_auto(wf_id: str) -> dict:
    """只运行 auto 目录中的工作流。"""
    path = AUTO / (wf_id + '.json')
    if not path.is_file():
        # prefix
        matches = list(AUTO.glob(wf_id + '*.json'))
        if len(matches) != 1:
            return {'ok': False, 'error': 'auto 中不存在该工作流'}
        path = matches[0]
    wf = json.loads(path.read_text(encoding='utf-8'))
    if wf.get('status') != 'auto':
        return {'ok': False, 'error': 'status 不是 auto'}
    import aos_goal
    objective = (wf.get('inputs') or {}).get('objective') or wf.get('objective_template')
    result = aos_goal.submit(objective, enqueue=False, auto_run=True)
    return {'ok': bool(result.get('ok')), 'workflow_id': wf.get('id'), 'goal': result}


def list_workflows() -> dict:
    staging = [p.stem for p in STAGING.glob('*.json')] if STAGING.is_dir() else []
    auto = [p.stem for p in AUTO.glob('*.json')] if AUTO.is_dir() else []
    return {'staging': staging, 'auto': auto, 'templates': sorted(TEMPLATES.keys())}


if __name__ == '__main__':
    import argparse
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest='action', required=True)
    c = sub.add_parser('create')
    c.add_argument('--template', required=True)
    sub.add_parser('draft-experience')
    t = sub.add_parser('test')
    t.add_argument('--id', required=True)
    pr = sub.add_parser('promote')
    pr.add_argument('--id', required=True)
    r = sub.add_parser('run')
    r.add_argument('--id', required=True)
    sub.add_parser('list')
    a = p.parse_args()
    if a.action == 'create':
        print(json.dumps(create_from_template(a.template), ensure_ascii=False, indent=2))
    elif a.action == 'draft-experience':
        print(json.dumps(draft_from_experience(), ensure_ascii=False, indent=2))
    elif a.action == 'test':
        print(json.dumps(test_workflow(a.id), ensure_ascii=False, indent=2))
    elif a.action == 'promote':
        print(json.dumps(promote(a.id), ensure_ascii=False, indent=2))
    elif a.action == 'run':
        print(json.dumps(run_auto(a.id), ensure_ascii=False, indent=2))
    elif a.action == 'list':
        print(json.dumps(list_workflows(), ensure_ascii=False, indent=2))
