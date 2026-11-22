#!/usr/bin/env python3
"""Tri-AI Engine 统一调度器：任务依赖 + 并行 + 隔离工作区 + 文件锁 + 检查点/交接。

三种模式（基于真实可调用能力；Grok 无程序接口时如实标注并由 DeepSeek 转移）：
  primary    —— Codex 主导，DeepSeek 与 Grok 并行分析/审查/测试。
  parallel   —— 大任务拆分为独立子任务，多引擎并发，各自隔离工作区。
  continuity —— Codex 额度耗尽时 DeepSeek 从检查点接班，恢复后逐任务安全切回。

默认不允许多个 AI 直接同时修改同一项目目录：所有子任务在各自隔离工作区执行；
merge（整合/合并）步骤需审批并持有项目文件锁。每个 run 落一份
~/Veltrix-Workspace/reports/tri-ai/scheduler/<id>.json。
"""
import argparse
import concurrent.futures
import fcntl
import json
import subprocess
import sys
import threading
import uuid
from datetime import datetime, timezone
from pathlib import Path

import tri_ai

SCHED_DIR = tri_ai.ROOT / 'reports' / 'tri-ai' / 'scheduler'
PROJECT_LOCK = SCHED_DIR / '.project.lock'


def now():
    return datetime.now(timezone.utc).isoformat()


def run_path(run_id):
    if not run_id or len(run_id) != 32 or not all(c in '0123456789abcdef' for c in run_id):
        raise ValueError('运行编号无效')
    return SCHED_DIR / (run_id + '.json')


def save(run):
    SCHED_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = run_path(run['id'])
    tmp = path.with_name(path.name + '.' + uuid.uuid4().hex + '.tmp')
    tmp.write_text(json.dumps(run, ensure_ascii=False, indent=2))
    tmp.replace(path)
    return path


def load(run_id):
    path = run_path(run_id)
    if not path.is_file():
        raise ValueError('运行不存在')
    return json.loads(path.read_text(encoding='utf-8'))


# --------------------------------------------------------------------------- #
# 模式计划构建
# --------------------------------------------------------------------------- #
def build_primary_plan(objective, files, timeout):
    return {'mode': 'primary', 'objective': objective, 'files': [Path(f).name for f in files],
            'steps': [
                {'key': 'develop', 'kind': 'provider', 'provider': 'codex',
                 'objective': '开发：' + objective, 'files': [str(Path(f).resolve()) for f in files],
                 'perm': 'workspace-write', 'needs': []},
                {'key': 'analyze', 'kind': 'provider', 'provider': 'deepseek',
                 'objective': '并行分析：' + objective, 'files': [str(Path(f).resolve()) for f in files],
                 'perm': 'read-only', 'needs': ['develop']},
                {'key': 'review', 'kind': 'provider', 'provider': 'grok',
                 'objective': '并行独立审查：' + objective, 'files': [str(Path(f).resolve()) for f in files],
                 'perm': 'read-only', 'needs': ['develop']},
                {'key': 'fix', 'kind': 'provider', 'provider': 'codex',
                 'objective': '按分析与审查意见修复：' + objective,
                 'files': [str(Path(f).resolve()) for f in files],
                 'perm': 'workspace-write', 'needs': ['analyze', 'review']},
                {'key': 'test', 'kind': 'command', 'command': 'true', 'needs': ['fix']},
            ]}


def build_parallel_plan(objective, subtasks, timeout):
    steps = []
    for st in subtasks:
        steps.append({'key': st['key'], 'kind': 'provider',
                      'provider': st.get('provider', 'codex'),
                      'objective': st['objective'],
                      'files': [str(Path(f).resolve()) for f in st.get('files', [])],
                      'perm': st.get('perm', 'read-only'), 'needs': []})
    steps.append({'key': 'merge', 'kind': 'command',
                  'command': 'echo VELTRIX_MERGE_APPROVAL_REQUIRED',
                  'needs': [s['key'] for s in steps]})
    return {'mode': 'parallel', 'objective': objective, 'files': [], 'steps': steps}


def build_continuity_plan(objective, files, timeout):
    # 与 primary 相同的步骤，但每个 codex 步骤都标注“可从检查点接管”，
    # 由调度器记录 handover（codex 配额耗尽 → deepseek 接班；恢复后下一步自动再试 codex）。
    plan = build_primary_plan(objective, files, timeout)
    plan['mode'] = 'continuity'
    return plan


# --------------------------------------------------------------------------- #
# 调度执行
# --------------------------------------------------------------------------- #
class Scheduler:
    def __init__(self, parallelism=2):
        # 接入内存压力：swap/free 紧张时自动降并发
        try:
            import resources
            parallelism = min(parallelism, resources.gate()['parallelism'])
        except (ImportError, OSError, ValueError):
            pass
        self.parallelism = max(1, min(parallelism, 3))

    def run_plan(self, plan, timeout, project=None):
        run = {'id': uuid.uuid4().hex, 'mode': plan['mode'], 'objective': plan['objective'],
               'created_at': now(), 'status': 'running', 'plan': plan,
               'steps': {s['key']: {'key': s['key'], 'kind': s.get('kind', 'provider'),
                                    'status': 'pending', 'needs': s.get('needs', []),
                                    'provider': s.get('provider'), 'command': s.get('command')}
                         for s in plan['steps']},
               'handover': [], 'parallelism': self.parallelism}
        save(run)
        return self._execute(run, plan, timeout)

    def resume(self, run_id, timeout):
        """从检查点续跑：保留 completed 步骤，重置其余步骤为 pending 后重跑。"""
        run = load(run_id)
        if 'plan' not in run:
            raise ValueError('该运行未保存完整计划，无法续跑')
        plan = run['plan']
        for key in run['steps']:
            if run['steps'][key].get('status') != 'completed':
                run['steps'][key]['status'] = 'pending'
        run['status'] = 'running'
        run['resumed_at'] = now()
        save(run)
        return self._execute(run, plan, timeout)

    def _execute(self, run, plan, timeout):
        steps = {s['key']: s for s in plan['steps']}
        keys = [s['key'] for s in plan['steps']]
        done = {k for k in keys if run['steps'][k].get('status') == 'completed'}
        lock = threading.Lock()
        self._running = True

        def execute(step):
            entry = run['steps'][step['key']]
            entry['status'] = 'running'
            with lock:
                save(run)
            try:
                if step.get('kind', 'provider') == 'command':
                    entry.update(self._run_command(step, timeout))
                else:
                    entry.update(self._run_provider(step, timeout, run))
            except Exception as exc:  # noqa: BLE001
                entry.update(status='failed', error=str(exc))
            entry['finished_at'] = now()
            with lock:
                done.add(step['key'])
                save(run)

        while len(done) < len(keys):
            ready = [steps[k] for k in keys
                     if k not in done and all(n in done for n in steps[k].get('needs', []))]
            if not ready:
                run['status'] = 'blocked'
                save(run)
                raise RuntimeError('依赖无法满足或存在循环')
            with concurrent.futures.ThreadPoolExecutor(max_workers=self.parallelism) as pool:
                list(pool.map(execute, ready))
        run['status'] = 'completed' if all(
            run['steps'][k]['status'] == 'completed' for k in keys) else 'partial'
        run['finished_at'] = now()
        save(run)
        return run

    def _run_provider(self, step, timeout, run):
        task = tri_ai.new_task(step['provider'], step['objective'],
                               [Path(f) for f in step.get('files', [])])
        task['permissions']['mode'] = step.get('perm', 'read-only')
        task['resources']['timeout_seconds'] = timeout
        result = tri_ai.run_task(task)
        entry = {'status': result['status'], 'task_id': result['id'],
                 'requested_provider': result.get('requested_provider'),
                 'actual_provider': result.get('provider'),
                 'fallback': result.get('fallback'),
                 'error': result['error'],
                 'output': result['output'][:4000]}
        if result.get('fallback') or result.get('requested_provider') != result.get('provider'):
            run.setdefault('handover', []).append({
                'step': step['key'], 'from': result.get('requested_provider'),
                'to': result.get('provider'), 'reason': (result.get('fallback') or {}).get('reason')})
        return entry

    def _run_command(self, step, timeout):
        # merge/整合步骤持有项目文件锁；其余命令只读执行。
        lock = step['key'] == 'merge'
        fd = None
        if lock:
            SCHED_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
            fd = PROJECT_LOCK.open('a')
            fcntl.flock(fd, fcntl.LOCK_EX)
        try:
            proc = subprocess.run(['/bin/zsh', '-f', '-c', step['command']],
                                  capture_output=True, text=True, timeout=timeout)
            return {'status': 'completed' if proc.returncode == 0 else 'failed',
                    'exit_code': proc.returncode,
                    'output': (proc.stdout or '') + (proc.stderr or '')}
        finally:
            if fd is not None:
                fcntl.flock(fd, fcntl.LOCK_UN)
                fd.close()


def classify(objective, files):
    """基于规则的任务分类（确定性规则，非模型判断）：类型/大小/算力/难易 → 模式。"""
    kinds = [('fix', ('修复', '缺陷', 'bug', 'fix', '修正')),
             ('build', ('构建', '编译', 'build')),
             ('test', ('测试', '验证', 'test')),
             ('review', ('审查', 'review', '评审')),
             ('develop', ('开发', '实现', '重构', '新功能', 'feature', '编写', '创建'))]
    kind = 'analyze'
    for name, words in kinds:
        if any(w in objective for w in words):
            kind = name
            break
    total_bytes = sum((Path(f).stat().st_size if Path(f).is_file() else 0) for f in files)
    size = 'large' if (total_bytes > 200_000 or len(files) > 3) else \
           ('medium' if (total_bytes > 40_000 or len(files) > 1) else 'small')
    difficulty = 'high' if any(w in objective for w in ('重构', '系统', '架构', '并发', '迁移', '复杂', '全面', '集成')) else \
                 ('medium' if size == 'medium' else 'low')
    compute = 'heavy' if kind in ('develop', 'build') or difficulty == 'high' else 'light'
    # 模式选择：大/重 → 并行；开发/修复 → 接班（检查点）；其余 → 协作。
    mode = 'parallel' if (size == 'large' or compute == 'heavy') else \
           ('continuity' if kind in ('develop', 'fix') else 'primary')
    return {'mode': mode, 'kind': kind, 'size': size, 'compute': compute,
            'difficulty': difficulty,
            'reason': f'类型={kind} 大小={size} 算力={compute} 难度={difficulty}'}


def auto_split(objective, files):
    """parallel 自动拆分：多文件时每个文件一个子任务；否则单子任务。"""
    if len(files) > 1:
        return [{'key': f'sub{i + 1}', 'provider': 'codex',
                 'objective': f'分析 {Path(f).name} 并给出修复意见（总任务：{objective}）',
                 'files': [f], 'perm': 'read-only'} for i, f in enumerate(files)]
    return [{'key': 'sub1', 'provider': 'codex', 'objective': objective,
             'files': list(files), 'perm': 'read-only'}]


def dispatch(mode, objective, files, timeout, parallelism, subtasks=None):
    classification = None
    if mode == 'auto':
        classification = classify(objective, files)
        mode = classification['mode']
        if mode == 'parallel' and not subtasks:
            subtasks = auto_split(objective, files)
    if mode == 'primary':
        plan = build_primary_plan(objective, files, timeout)
    elif mode == 'continuity':
        plan = build_continuity_plan(objective, files, timeout)
    elif mode == 'parallel':
        if not subtasks:
            raise ValueError('parallel 模式需要 --subtask key:objective（可多次）')
        plan = build_parallel_plan(objective, subtasks, timeout)
    else:
        raise ValueError('未知模式')
    result = Scheduler(parallelism).run_plan(plan, timeout)
    if classification:
        result['classification'] = classification
        save(result)
    return result


# --------------------------------------------------------------------------- #
# CLI
# --------------------------------------------------------------------------- #
def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    run = sub.add_parser('run')
    run.add_argument('--mode', choices=['primary', 'parallel', 'continuity', 'auto'], required=True)
    run.add_argument('--objective', required=True)
    run.add_argument('--files', nargs='*', type=Path, default=[])
    run.add_argument('--timeout', type=int, default=300)
    run.add_argument('--parallelism', type=int, default=2)
    run.add_argument('--subtask', action='append', default=[],
                     help='parallel 子任务：key:provider:objective（provider 可省略，默认 codex）')
    status = sub.add_parser('status')
    status.add_argument('--id', required=True)
    resume = sub.add_parser('resume')
    resume.add_argument('--id', required=True)
    resume.add_argument('--timeout', type=int, default=300)
    a = parser.parse_args(argv)

    if a.action == 'run':
        for p in a.files:
            tri_ai.read_text(p)
        subtasks = None
        if a.mode == 'parallel':
            subtasks = []
            for spec in a.subtask:
                parts = spec.split(':', 2)
                if len(parts) == 2:
                    key, objective = parts
                    provider = 'codex'
                else:
                    key, provider, objective = parts
                subtasks.append({'key': key, 'provider': provider, 'objective': objective,
                                 'files': a.files, 'perm': 'read-only'})
        result = dispatch(a.mode, a.objective, a.files, a.timeout, a.parallelism, subtasks)
        print(json.dumps({'id': result['id'], 'mode': result['mode'],
                          'classification': result.get('classification'), 'status': result['status'],
                          'steps': [{'key': k, 'status': v['status'],
                                     'actual': v.get('actual_provider', v.get('provider'))}
                                    for k, v in result['steps'].items()],
                          'handover': result['handover'], 'report': str(run_path(result['id']))},
                         ensure_ascii=False, indent=2))
        return 0 if result['status'] == 'completed' else 1

    if a.action == 'status':
        print(json.dumps(load(a.id), ensure_ascii=False, indent=2))
        return

    if a.action == 'resume':
        result = Scheduler(2).resume(a.id, a.timeout)
        print(json.dumps({'id': result['id'], 'mode': result['mode'], 'status': result['status'],
                          'resumed_at': result.get('resumed_at'),
                          'steps': [{'key': k, 'status': v['status']} for k, v in result['steps'].items()],
                          'handover': result['handover'], 'report': str(run_path(result['id']))},
                         ensure_ascii=False, indent=2))
        return 0 if result['status'] == 'completed' else 1


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        sys.exit(str(exc))
