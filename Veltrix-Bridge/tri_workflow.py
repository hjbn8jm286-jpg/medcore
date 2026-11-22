#!/usr/bin/env python3
"""Tri-AI Engine 协同工作流：Codex 开发 → Claude 审查 → DeepSeek 分析 → Codex 修复 → 测试 → 统一报告。

串行执行，绝不并发修改同一工作区。每个阶段独立落一条 tri_ai 任务记录，结论各自保留；
意见冲突时不在代码里强行消解，由测试结果和用户决策定下一步。无自动接口的 AI（Grok）走
人工交接；未接通/额度受限的 AI（Codex）如实标记，不伪造。统一报告落到
~/Veltrix-Workspace/reports/tri-ai/workflows/<id>.json。
"""
import argparse
import json
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

import tri_ai

ROOT = Path.home() / 'Veltrix-Workspace'
WF_DIR = ROOT / 'reports' / 'tri-ai' / 'workflows'

STAGES = [
    ('develop', 'codex', '开发'),
    ('review', 'claude', '独立审查'),
    ('analyze', 'deepseek', '替代方案分析 / 逻辑检查'),
    ('fix', 'codex', '修复'),
    ('test', 'test', '测试'),
    ('report', 'report', '统一报告'),
]
ROLES = {key: role for key, _kind, role in STAGES}


def now():
    return datetime.now(timezone.utc).isoformat()


def wf_path(wf_id):
    if not wf_id or len(wf_id) != 32 or not all(c in '0123456789abcdef' for c in wf_id):
        raise ValueError('工作流编号无效')
    return WF_DIR / (wf_id + '.json')


def save_wf(wf):
    WF_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = wf_path(wf['id'])
    tmp = path.with_name(path.name + '.' + uuid.uuid4().hex + '.tmp')
    tmp.write_text(json.dumps(wf, ensure_ascii=False, indent=2))
    tmp.replace(path)
    return path


def load_wf(wf_id):
    path = wf_path(wf_id)
    if not path.is_file():
        raise ValueError('工作流不存在')
    return json.loads(path.read_text(encoding='utf-8'))


def run_provider_stage(wf, key, provider, objective, files, mode, timeout):
    task = tri_ai.new_task(provider, objective, files)
    task['permissions']['mode'] = mode
    task['resources']['timeout_seconds'] = timeout
    task = tri_ai.run_task(task)
    stage = {'key': key, 'kind': provider, 'role': ROLES[key],
             'task_id': task['id'], 'status': task['status'],
             'provider': task.get('provider', provider),
             'requested_provider': task.get('requested_provider', provider),
             'fallback': task.get('fallback'),
             'error': task['error'], 'report': str(tri_ai.task_path(task['id']))}
    if task['status'] == 'completed':
        stage['output'] = task['output']
    elif task['status'] == 'handoff':
        package = wf_workdir(wf) / (key + '-review-package.txt')
        package.write_text('客观任务说明\n' + objective + '\n\n待审查文件见工作目录 inputs/',
                           encoding='utf-8')
        stage['package'] = str(package)
        stage['note'] = '无自动接口：请人工在 Grok Bot 客户端提交，再用 import-review 导入回复'
    wf['stages'].append(stage)
    wf['status'] = 'running'
    save_wf(wf)
    return task


def wf_workdir(wf):
    path = tri_ai.WORK_ROOT / 'workflow' / wf['id']
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    return path


def run_test_stage(wf, command, timeout):
    workdir = wf_workdir(wf)
    (workdir / 'outputs').mkdir(exist_ok=True)
    proc = subprocess.run(['/bin/zsh', '-f', '-c', command], cwd=str(workdir),
                          capture_output=True, text=True, timeout=timeout)
    stage = {'key': 'test', 'kind': 'test', 'role': '测试', 'command': command,
             'exit_code': proc.returncode,
             'output': (proc.stdout or '') + (proc.stderr or ''),
             'status': 'completed' if proc.returncode == 0 else 'failed'}
    wf['stages'].append(stage)
    save_wf(wf)
    return stage


def build_report(wf):
    conclusions = {}
    conflicts = []
    statuses = [s['status'] for s in wf['stages'] if s['key'] != 'report']
    for s in wf['stages']:
        if s['key'] == 'report':
            continue
        conclusions[s['key']] = {'role': s['role'], 'kind': s['kind'],
                                 'status': s['status'],
                                 'output': s.get('output', '')[:4000],
                                 'error': s.get('error', '')}
    # 冲突保留：各阶段结论不同就并排列出，不做自动消解；最终由测试/用户裁决。
    non_completed = [s['key'] for s in wf['stages']
                     if s['key'] != 'report' and s['status'] not in ('completed',)]
    if non_completed:
        conflicts.append({'unresolved': non_completed,
                          'note': '上述阶段未产出或需人工交接，最终结论以测试结果与用户决策为准'})
    stage = {'key': 'report', 'kind': 'report', 'role': '统一报告', 'status': 'completed',
             'conclusions': conclusions, 'conflicts': conflicts}
    wf['stages'].append(stage)
    wf['status'] = 'completed' if all(s in ('completed', 'handoff') for s in statuses) else 'partial'
    wf['finished_at'] = now()
    save_wf(wf)
    return stage


def run_workflow(objective, project, files, mode, timeout, test_command):
    wf = {'id': uuid.uuid4().hex, 'objective': objective, 'project': project,
          'created_at': now(), 'status': 'running', 'stages': []}
    save_wf(wf)
    # 1) Codex 开发
    run_provider_stage(wf, 'develop', 'codex', '开发任务：' + objective, files, 'workspace-write', timeout)
    # 2) Claude Code 独立审查（自动；失败/未登录则按接管链转 DeepSeek）
    run_provider_stage(wf, 'review', 'claude', '独立审查：' + objective, files, 'read-only', timeout)
    # 3) DeepSeek 替代方案分析 / 逻辑检查（真实调用；提示词限定范围，避免超长探索）
    run_provider_stage(wf, 'analyze', 'deepseek',
                       '只依据给定文件做替代方案分析与逻辑检查，用不超过 8 条要点给出结论，'
                       '不要修改文件，不要做额外验证。目标：' + objective,
                       files, 'read-only', timeout)
    # 4) Codex 修复
    run_provider_stage(wf, 'fix', 'codex', '根据审查与分析意见修复：' + objective, files, 'workspace-write', timeout)
    # 5) 测试
    run_test_stage(wf, test_command, timeout)
    # 6) 统一报告
    build_report(wf)
    return wf


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    run = sub.add_parser('run')
    run.add_argument('--objective', required=True)
    run.add_argument('--project', default='.')
    run.add_argument('--files', nargs='*', type=Path, default=[])
    run.add_argument('--mode', choices=['read-only', 'workspace-write'], default='read-only')
    run.add_argument('--timeout', type=int, default=300)
    run.add_argument('--test', default='true', help='测试阶段真实执行的命令')
    imp = sub.add_parser('import-review')
    imp.add_argument('--id', required=True)
    imp.add_argument('--response', type=Path, required=True)
    rep = sub.add_parser('report')
    rep.add_argument('--id', required=True)
    a = parser.parse_args(argv)

    if a.action == 'run':
        for p in a.files:
            tri_ai.read_text(p)
        wf = run_workflow(a.objective, a.project, a.files, a.mode, a.timeout, a.test)
        print(json.dumps({'id': wf['id'], 'status': wf['status'],
                          'stages': [{'key': s['key'], 'status': s['status']}
                                     for s in wf['stages']],
                          'report': str(wf_path(wf['id']))}, ensure_ascii=False, indent=2))
        return 0 if wf['status'] == 'completed' else 1

    if a.action == 'import-review':
        wf = load_wf(a.id)
        stage = next((s for s in wf['stages'] if s['key'] == 'review'), None)
        if stage is None or stage['status'] != 'handoff':
            raise ValueError('当前工作流没有待导入的 Grok 审查交接')
        response = tri_ai.read_text(a.response).strip()
        if not response:
            raise ValueError('审查为空')
        stage['status'] = 'completed'
        stage['output'] = response
        stage['note'] = '人工导入的 Grok 审查回复'
        save_wf(wf)
        print(json.dumps({'id': wf['id'], 'review': 'imported'}, ensure_ascii=False))
        return

    if a.action == 'report':
        print(json.dumps(load_wf(a.id), ensure_ascii=False, indent=2))
        return


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        sys.exit(str(exc))
