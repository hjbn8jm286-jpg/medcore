#!/usr/bin/env python3
"""VELTRIX Evolution Lab —— 隔离的自我演进实验室。

流程：创建隔离克隆/分支 → 分析代码 → 提出改进方案 → 三 AI 实现/审查 → 虚拟机/本机测试
→ 修改前后对比 → 候选版本 + 验收报告。不得在未经授权时部署到稳定主系统。

状态：created → running → candidate → approved / failed。部署必须显式 approve。

CLI：
  evolution.py create --project <repo> --goal "降低 tri-ai-sample 的除零风险"
  evolution.py run --id <lab>
  evolution.py status [--id]
  evolution.py report --id <lab>
  evolution.py approve --id <lab>
"""
import argparse
import json
import shutil
import subprocess
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
LAB_ROOT = ROOT / 'evolution'

import ai_hub as hub
import policy


def now():
    return datetime.now(timezone.utc).isoformat()


def lab_path(lab_id):
    if not lab_id or len(lab_id) != 32 or not all(c in '0123456789abcdef' for c in lab_id):
        raise ValueError('实验室编号无效')
    return LAB_ROOT / (lab_id + '.json')


def save(lab):
    LAB_ROOT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = lab_path(lab['id'])
    tmp = path.with_name(path.name + '.' + uuid.uuid4().hex + '.tmp')
    tmp.write_text(json.dumps(lab, ensure_ascii=False, indent=2), encoding='utf-8')
    tmp.replace(path)
    return path


def load(lab_id):
    path = lab_path(lab_id)
    if not path.is_file():
        raise ValueError('实验室不存在')
    return json.loads(path.read_text(encoding='utf-8'))


def git(repo, *args):
    return subprocess.run(['git', '-C', str(repo), *args],
                          capture_output=True, text=True)


def create(project, goal):
    source = Path(project).resolve()
    if not source.is_dir():
        raise ValueError('项目目录不存在：' + str(source))
    lab_id = uuid.uuid4().hex
    repo = LAB_ROOT / lab_id / 'repo'
    repo.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if (source / '.git').exists():
        subprocess.run(['git', 'clone', '-q', str(source), str(repo)], check=True)
    else:
        shutil.copytree(source, repo)
        git(repo, 'init', '-q')
        git(repo, 'add', '-A')
        subprocess.run(['git', '-C', str(repo), '-c', 'user.email=evo@local',
                        '-c', 'user.name=evo', 'commit', '-qm', 'init'])
    branch = 'evo/' + lab_id[:8]
    git(repo, 'checkout', '-qb', branch)
    lab = {'id': lab_id, 'project': str(source), 'goal': goal,
           'repo': str(repo), 'branch': branch, 'status': 'created',
           'created_at': now(), 'steps': {}, 'report': None}
    save(lab)
    return lab


def detect_files(repo, limit=8):
    exts = ('.py', '.swift', '.sh', '.js', '.ts', '.md')
    files = [p for p in sorted(Path(repo).rglob('*'))
             if p.is_file() and p.suffix in exts and '.git' not in p.parts][:limit]
    return files


def run_ai(provider, objective, files, mode='read-only', timeout=180, project=None):
    task = hub.new_adapter_task(provider, objective, files, mode=mode, timeout=timeout,
                                project=project)
    return hub.run_adapter_task(task)


def run(lab, test_command='python3 -m py_compile $(git -C . ls-files "*.py")'):
    repo = Path(lab['repo'])
    files = detect_files(repo)
    lab['status'] = 'running'
    save(lab)
    # 1) 分析
    analysis = run_ai('deepseek', '分析以下项目的改进点：' + lab['goal'], files)
    lab['steps']['analyze'] = {'status': analysis['status'], 'output': analysis['output'][:4000],
                               'error': analysis['error'], 'provider': analysis['provider']}
    # 1.5) 实现（Codex 主力；额度耗尽→DeepSeek；workspace-write 于隔离 worktree）
    implement = run_ai('codex', '直接修改工作区文件实现以下改进，必须实际写入文件（不要只输出方案）：' + lab['goal'], files,
                       mode='workspace-write', timeout=300, project=repo)
    lab['steps']['implement'] = {'status': implement['status'],
                                 'provider': implement['provider'],
                                 'worktree': implement.get('workdir'),
                                 'output': (implement['output'] or '')[:2000],
                                 'error': implement['error'],
                                 'note': '改动在隔离 worktree 分支，合并需审批'}
    # 2) 审查（Claude 独立审查，失败按接管链）
    review = run_ai('claude', '独立审查改进方案与风险：' + lab['goal'], files)
    lab['steps']['review'] = {'status': review['status'], 'output': review['output'][:4000],
                              'error': review['error'], 'provider': review['provider']}
    # 3) 测试（在实验室副本上真实执行）
    test = subprocess.run(['/bin/zsh', '-f', '-c', test_command], cwd=str(repo),
                          capture_output=True, text=True, timeout=300)
    lab['steps']['test'] = {'status': 'completed' if test.returncode == 0 else 'failed',
                            'exit_code': test.returncode,
                            'output': (test.stdout + test.stderr)[-3000:]}
    # 4) 对比（实验室分支 + 实现 worktree 的 diff）
    diff = git(repo, 'diff', '--stat')
    worktree = lab['steps']['implement'].get('worktree')
    wt_diff = ''
    if worktree and Path(worktree).is_dir():
        wt = subprocess.run(['git', '-C', str(worktree), 'diff', '--stat'],
                            capture_output=True, text=True)
        wt_diff = wt.stdout.strip()
    combined = (diff.stdout.strip() + '\n' + wt_diff).strip()
    lab['steps']['compare'] = {
        'diff_stat': diff.stdout.strip() or '（实验室分支暂无改动）',
        'worktree_diff_stat': wt_diff or '（worktree 暂无改动）',
        'changed_files': len([line for line in combined.splitlines() if line.strip()]),
    }
    # 5) 候选与验收（不自动部署）
    accepted = (lab['steps']['analyze']['status'] == 'completed'
                and lab['steps']['test']['status'] == 'completed')
    lab['status'] = 'candidate' if accepted else 'failed'
    lab['report'] = {
        'goal': lab['goal'],
        'branch': lab['branch'],
        'analysis': lab['steps']['analyze']['status'],
        'implement': lab['steps']['implement']['status'],
        'review': lab['steps']['review']['status'],
        'test': lab['steps']['test']['status'],
        'diff_stat': lab['steps']['compare']['diff_stat'],
        'worktree_diff_stat': lab['steps']['compare']['worktree_diff_stat'],
        'accepted': accepted,
        'note': '候选版本未部署；部署需 approve。实现改动在隔离 worktree 分支，合并需人工/审批。',
    }
    lab['finished_at'] = now()
    save(lab)
    return lab


def vmtest(lab_id, node, test_command="python3 -m py_compile $(find . -name '*.py' -type f)"):
    """把实验室副本流式同步到指定 VM 并在 VM 内执行测试（真实 VM 测试）。"""
    lab = load(lab_id)
    repo = Path(lab['repo'])
    archive = subprocess.run(['tar', '-C', str(repo), '-czf', '-',
                              '--exclude=.git', '--exclude=__pycache__', '.'],
                             capture_output=True, timeout=120)
    if archive.returncode != 0:
        raise RuntimeError('打包失败：' + archive.stderr.decode('utf-8', 'ignore')[:200])
    target = '/tmp/evo-' + lab_id[:8]
    remote = ('rm -rf ' + target + ' && mkdir -p ' + target
              + ' && tar -xzf - -C ' + target + ' && cd ' + target + ' && ' + test_command)
    result = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10',
                             node, remote], input=archive.stdout,
                            capture_output=True, timeout=300)
    output = (result.stdout + result.stderr).decode('utf-8', 'ignore')[-2000:]
    lab['steps']['vmtest'] = {'node': node,
                              'status': 'completed' if result.returncode == 0 else 'failed',
                              'exit_code': result.returncode, 'output': output}
    save(lab)
    return lab['steps']['vmtest']


def handoff(lab_id, target='test'):
    """候选版本交给 Flow + Shield：部署任务默认进 WAITING_APPROVAL，不自动部署。"""
    import flow
    import memory
    lab = load(lab_id)
    if lab.get('status') not in ('candidate', 'approved'):
        raise ValueError('实验室状态不可交接：' + str(lab.get('status')))
    doc = flow.load()
    task = flow.create(doc, '部署 Evolution Lab 候选 ' + lab_id[:8] + ' 到 ' + target, priority=9)
    flow.save(doc)
    verdict = flow.gate(doc, task['id'])
    flow.save(doc)
    state = doc['tasks'][task['id']]['state']
    diff = str(lab.get('report', {}).get('diff_stat', ''))[:40]
    memory.add('progress',
               'Lab ' + lab_id[:8] + ' 候选（diff ' + diff + '）交接部署任务 '
               + task['id'][:8] + '，闸门 ' + verdict['tier'] + '，状态 ' + state,
               project='veltrix', source='system')
    return {'lab': lab_id, 'task': task['id'][:8], 'gate': verdict['tier'], 'state': state}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    create_p = sub.add_parser('create')
    create_p.add_argument('--project', required=True)
    create_p.add_argument('--goal', required=True)
    run_p = sub.add_parser('run')
    run_p.add_argument('--id', required=True)
    run_p.add_argument('--test', default='python3 -m py_compile $(git -C . ls-files "*.py")')
    status_p = sub.add_parser('status')
    status_p.add_argument('--id')
    report_p = sub.add_parser('report')
    report_p.add_argument('--id', required=True)
    approve_p = sub.add_parser('approve')
    approve_p.add_argument('--id', required=True)
    handoff_p = sub.add_parser('handoff')
    handoff_p.add_argument('--id', required=True)
    handoff_p.add_argument('--target', default='test')
    vm = sub.add_parser('vmtest')
    vm.add_argument('--id', required=True)
    vm.add_argument('--node', required=True)
    vm.add_argument('--test', default="python3 -m py_compile $(find . -name '*.py' -type f)")
    a = parser.parse_args(argv)

    if a.action == 'create':
        lab = create(a.project, a.goal)
        print(json.dumps({'id': lab['id'], 'repo': lab['repo'], 'branch': lab['branch']},
                         ensure_ascii=False, indent=2))
        return 0
    if a.action == 'run':
        lab = run(load(a.id), test_command=a.test)
        print(json.dumps({'id': lab['id'], 'status': lab['status'], 'report': lab['report']},
                         ensure_ascii=False, indent=2))
        return 0 if lab['status'] == 'candidate' else 1
    if a.action == 'approve':
        lab = load(a.id)
        lab['status'] = 'approved'
        lab['approved_at'] = now()
        save(lab)
        policy.audit({'kind': 'evolution_approve', 'target': lab['id'], 'branch': lab['branch']})
        print(json.dumps({'id': lab['id'], 'status': 'approved'}, ensure_ascii=False))
        return 0
    if a.action == 'vmtest':
        print(json.dumps(vmtest(a.id, a.node, a.test), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'handoff':
        print(json.dumps(handoff(a.id, a.target), ensure_ascii=False))
        return 0
    if a.action == 'status':
        LAB_ROOT.mkdir(parents=True, exist_ok=True, mode=0o700)
        labs = []
        for path in sorted(LAB_ROOT.glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:20]:
            try:
                item = json.loads(path.read_text(encoding='utf-8'))
                if a.id and item.get('id') != a.id:
                    continue
                labs.append({'id': item['id'], 'goal': item.get('goal'), 'status': item.get('status')})
            except (OSError, ValueError):
                continue
        print(json.dumps({'labs': labs}, ensure_ascii=False, indent=2))
        return 0
    if a.action == 'report':
        print(json.dumps(load(a.id), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
