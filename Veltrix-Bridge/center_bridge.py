#!/usr/bin/env python3
"""Veltrix Bridge: one client for the existing Mac-controlled task queue."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import time
import uuid

ROOT = Path.home() / 'Veltrix-Workspace'
RUNTIME = Path.home() / 'Library/Application Support/Codex Network Center'
SHARED = Path.home() / 'Mac-PD-Shared'
NODES = ('ubuntu', 'fedora', 'opensuse', 'arch', 'windows', 'macos-vm')
HERE = Path(__file__).resolve().parent


def digest(data):
    return hashlib.sha256(data).hexdigest()


def canonical(plan):
    return json.dumps(plan, sort_keys=True, ensure_ascii=False, separators=(',', ':')).encode()


def authorize(plan, approval, confirm_effects=False):
    expected = digest(canonical(plan))
    if approval != expected:
        print(json.dumps({'review_required': True, 'plan': plan,
                          'approval_sha256': expected}, ensure_ascii=False, indent=2))
        raise ValueError('请审阅完整目标、命令和输入，再用 --approve 指定该 SHA-256；未执行')
    if not confirm_effects:
        raise ValueError('必须明确确认命令的删除、覆盖及系统修改影响：添加 --confirm-effects；未执行')


def backend():
    path = RUNTIME / 'orchestrate.py'
    if not path.is_file():
        raise ValueError('找不到已安装的 Mac 中心；不会自动安装或切换执行器')
    spec = importlib.util.spec_from_file_location('veltrix_existing_orchestrator', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def safe_directory(base, relative):
    current = base
    for part in Path(relative).parts:
        if part in ('.', '..') or Path(relative).is_absolute():
            raise ValueError('目录路径无效')
        current = current / part
        if current.is_symlink():
            raise ValueError('工作区目录不能是符号链接：'+str(current))
        current.mkdir(exist_ok=True, mode=0o700)
    return current


def save_new(path, value):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with path.open('x', encoding='utf-8') as stream:
        json.dump(value, stream, ensure_ascii=False, indent=2)


def pressure():
    result = {}
    for key, argv in [('pressure', ['/usr/sbin/sysctl', '-n', 'kern.memorystatus_vm_pressure_level']),
                      ('swap', ['/usr/sbin/sysctl', '-n', 'vm.swapusage'])]:
        try:
            p = subprocess.run(argv, capture_output=True, text=True, timeout=5)
            result[key] = p.stdout.strip() if p.returncode == 0 else 'unknown'
        except (OSError, subprocess.TimeoutExpired):
            result[key] = 'unknown'
    result['queue_concurrency'] = 1
    result['heavy_work_recommended'] = result['pressure'] == '1'
    result['automatic_vm_shutdown'] = False
    return result


def selected_file(path, root):
    path = path.resolve(strict=True)
    if not path.is_file() or path.stat().st_size > 64 * 1024 * 1024:
        raise ValueError('输入必须是一个不超过 64 MiB 的文件')
    if not any(base.resolve() in path.parents for base in (root/'projects', root/'shared')):
        raise ValueError('仅选择工作区 projects 或 shared 内的文件副本')
    return path.read_bytes()


def artifact_source(art):
    name = art.get('name', '')
    if not name or Path(name).name != name or '/' in name or '\\' in name:
        raise ValueError('产物名称无效')
    if (SHARED/'Files').is_symlink():
        raise ValueError('产物父目录不能是符号链接')
    path = SHARED / 'Files' / name
    if path.is_symlink() or not path.is_file():
        raise ValueError('产物不存在或是符号链接')
    content = path.read_bytes()
    if len(content) != art.get('size') or digest(content) != art.get('sha256'):
        raise ValueError('产物大小或 SHA-256 不匹配；停止整合')
    return content


def collect(state, root):
    runid = state['id']
    if not re.fullmatch('[a-f0-9]{32}', runid):
        raise ValueError('运行编号无效')
    steps = state.get('steps', {})
    if not steps or any(v.get('result', {}).get('status') != 'completed' or v.get('result', {}).get('exit_code') != 0 for v in steps.values()):
        raise ValueError('所选节点尚未全部成功，未收取文件')
    if not all(v.get('result', {}).get('artifacts') for v in steps.values()):
        raise ValueError('所选节点缺少回传文件，不能认定文件交换成功')
    # Each collection has a new directory; retries cannot overwrite earlier results.
    destination = safe_directory(root, 'shared/received') / (runid + '-' + uuid.uuid4().hex[:8])
    items = []
    for key, step in state.get('steps', {}).items():
        task = step.get('result', {})
        if task.get('status') != 'completed' or task.get('exit_code') != 0:
            continue
        if not re.fullmatch('[a-z][a-z0-9_-]{0,39}', key):
            raise ValueError('步骤名称无效')
        for art in task.get('artifacts', []):
            content = artifact_source(art)
            destination.mkdir(parents=True, exist_ok=True, mode=0o700)
            safe_directory(destination, key)
            target = destination / key / art['name']
            with target.open('xb') as stream:
                stream.write(content)
            items.append({'step': key, 'target': step['target'], 'path': str(target),
                          'sha256': digest(content), 'size': len(content)})
    receipt = {'run_id': runid, 'state': state['status'], 'files': items}
    save_new(root/'reports'/('collection-' + uuid.uuid4().hex + '.json'), receipt)
    return receipt


def run_plan(plan, root, action, extra=None, resume=None):
    engine = backend()
    plan = engine.validate(plan)
    enforce_workload(plan)
    options = {'client': PressureClient(engine.Client(), plan)} if plan.get('workload') == 'heavy' else {}
    state, folder = engine.run_plan(plan, resume=resume, **options)
    receipt_id = state['id'] if not resume else state['id']+'-resume-'+uuid.uuid4().hex[:8]
    logs = root / 'logs' / receipt_id
    logs.mkdir(parents=True, exist_ok=True, mode=0o700)
    codes = {}
    metrics = {}
    for key, step in state['steps'].items():
        task = step.get('result', {})
        code = task.get('exit_code')
        codes[key] = code if step['status'] == 'completed' and task.get('status') == 'completed' and code is not None else (code or 1)
        if action == 'metrics' and codes[key] == 0:
            try:
                metric, _ = json.JSONDecoder().raw_decode(task.get('output', '').strip())
                if not isinstance(metric, dict):
                    raise ValueError('metrics must be an object')
                required = ('cpus', 'memory_total_kib', 'memory_free_kib', 'disk_total_kib', 'disk_free_kib')
                if any(type(metric.get(k)) not in (int, float) or metric[k] < 0 for k in required):
                    raise ValueError('invalid metrics')
                metrics[step['target']] = {**metric, 'checked': task.get('finished')}
            except (ValueError, TypeError):
                codes[key] = 1
        if action == 'send' and (not task.get('artifacts') or any(a.get('sha256') != (extra or {}).get('sha256') for a in task.get('artifacts', []))):
            codes[key] = 1
        if action == 'test' and 'veltrix-ok' not in task.get('output', '').splitlines():
            codes[key] = 1
        with (logs/(key+'.log')).open('x') as stream:
            stream.write(task.get('output', '') + '\n' + str(task.get('error') or step.get('error') or ''))
    expected_steps = {step['key']: step['target'] for step in plan.get('steps', [])}
    actual_steps = {key: step['target'] for key, step in state['steps'].items()}
    complete_coverage = bool(expected_steps) and expected_steps == actual_steps
    passed = complete_coverage and state['status'] == 'completed' and bool(codes) and all(c == 0 for c in codes.values())
    receipt = {'action': action, 'verified': passed, 'complete_coverage': complete_coverage, 'run_id': state['id'], 'status': state['status'],
               'codes': codes, 'resources': metrics, 'source_report': str(folder/'state.json'), 'logs': str(logs),
               'host': pressure(), **(extra or {})}
    save_new(root/'reports'/(receipt_id+'.json'), receipt)
    print(json.dumps(receipt, ensure_ascii=False, indent=2))
    print(root/'reports'/(receipt_id+'.json'))
    return 0 if passed else 1


def probe(node):
    if node == 'windows':
        return ("$o=Get-CimInstance Win32_OperatingSystem;$c=Get-CimInstance Win32_ComputerSystem;"
                "$d=Get-CimInstance Win32_LogicalDisk -Filter \"DeviceID='C:'\";"
                "@{os=$o.Caption;version=$o.Version;user=$env:USERNAME;"
                "architecture=[Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString();"
                "logical_cpus=$c.NumberOfLogicalProcessors;total_memory_kib=$o.TotalVisibleMemorySize;"
                "free_memory_kib=$o.FreePhysicalMemory;disk_free_bytes=$d.FreeSpace;"
                "checked_utc=[DateTime]::UtcNow.ToString('o')}|ConvertTo-Json")
    return """set -eu
date -u '+%Y-%m-%dT%H:%M:%SZ'
uname -sm
id -un
df -Pk /
case $(uname -s) in
Darwin) sysctl -n hw.logicalcpu hw.memsize; vm_stat ;;
Linux) cat /etc/os-release; getconf _NPROCESSORS_ONLN; awk '/MemTotal|MemAvailable/' /proc/meminfo ;;
esac"""


def enforce_workload(plan):
    workload = plan.get('workload', 'normal')
    if workload not in ('normal', 'heavy'):
        raise ValueError('未知负载类型')
    if workload == 'heavy' and not pressure()['heavy_work_recommended']:
        raise ValueError('内存压力偏高或未知，重负载任务尚未派发；释放资源后重新审阅执行，不自动关闭虚拟机')


class PressureClient:
    """Recheck each submission/approval; do not stop already-running tasks."""
    def __init__(self, client, plan):
        self.client, self.plan = client, plan

    def call(self, path, data=None):
        if path in ('status', 'tasks', 'approve'):
            enforce_workload(self.plan)
        if path == 'approve':
            current = (data or {}).get('id')
            status = self.client.call('status')
            if any(t['id'] != current and t['status'] in ('approved', 'running') for t in status['tasks']):
                raise ValueError('队列正在执行其他任务；重负载步骤保持未批准，稍后核对并恢复')
        return self.client.call(path, data) if data is not None else self.client.call(path)

    def upload(self, name, content):
        return self.client.upload(name, content)


def resume_review(plan, ident):
    return {'operation': 'resume', 'run_id': ident, 'plan': plan}


def resource_budget():
    return {'physical_gib': 32, 'host_reserve_gib': 12, 'guest_target_gib': 18,
            'guest_ceiling_gib': 20, 'concurrency': 1, 'automatic_shutdown': False,
            'proposed_guest_gib': {'ubuntu': 4, 'fedora': 4, 'opensuse': 3,
                                   'arch': 2, 'windows': 8, 'macos-vm': 8},
            'examples': ['Ubuntu + Fedora = 8 GiB', 'Windows + Ubuntu + Arch = 14 GiB',
                         'macOS VM + Fedora = 12 GiB'],
            'applied': False, 'host': pressure()}


def metrics_probe(node):
    if node == 'windows':
        return ("$o=Get-CimInstance Win32_OperatingSystem;$c=Get-CimInstance Win32_ComputerSystem;"
                "$d=Get-CimInstance Win32_LogicalDisk -Filter \"DeviceID='C:'\";"
                "@{cpus=[int]$c.NumberOfLogicalProcessors;memory_total_kib=[long]$o.TotalVisibleMemorySize;"
                "memory_free_kib=[long]$o.FreePhysicalMemory;disk_total_kib=[long]($d.Size/1024);"
                "disk_free_kib=[long]($d.FreeSpace/1024);memory_measure='free'}|ConvertTo-Json -Compress")
    prefix = "set -eu\nset -- $(df -Pk / | tail -1); total=$2; available=$4\n"
    if node == 'macos-vm':
        prefix += "cpu=$(sysctl -n hw.logicalcpu); mem=$(($(sysctl -n hw.memsize)/1024)); free=$(vm_stat | awk '/page size/ {for(i=1;i<=NF;i++) if($i==\"size\") p=$(i+2)} /Pages free:/ {gsub(/\\./,\"\",$3); f=$3} END {printf \"%.0f\", f*p/1024}'); measure=free\n"
    else:
        prefix += "cpu=$(getconf _NPROCESSORS_ONLN); mem=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo); free=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo); measure=available\n"
    return prefix + "printf '{\"cpus\":%s,\"memory_total_kib\":%s,\"memory_free_kib\":%s,\"disk_total_kib\":%s,\"disk_free_kib\":%s,\"memory_measure\":\"%s\"}\\n' \"$cpu\" \"$mem\" \"$free\" \"$total\" \"$available\" \"$measure\""


def dashboard(root):
    status = backend().Client().call('status')
    nodes = [{'id': 'windows', **status['windows_worker']}] + status.get('linux_nodes', [])
    metrics = {}
    reports = sorted((root/'reports').glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)
    for report in reports[:100]:
        try:
            data = json.loads(report.read_text())
            for node, value in data.get('resources', {}).items():
                if node not in metrics and data.get('codes', {}).get(node) == 0:
                    metrics[node] = value
        except (OSError, ValueError, AttributeError):
            continue
    runs = []
    folder = SHARED/'Orchestration'
    for path in sorted(folder.glob('*/state.json'), key=lambda p:p.stat().st_mtime, reverse=True)[:15]:
        try:
            s = json.loads(path.read_text())
            runs.append({k:s.get(k) for k in ('id', 'objective', 'status', 'error')})
        except (OSError, ValueError):
            continue
    return {'nodes': [{**n, 'resources': metrics.get(n['id'])} for n in nodes],
            'host': pressure(), 'budget': resource_budget(), 'runs': runs,
            'tasks': [{**{k:t.get(k) for k in ('id','target','status','exit_code','created','error')},
                       'text': t.get('text','')[:12000], 'output':t.get('output','')[-24000:]}
                      for t in status.get('tasks', [])[:20]]}


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--workspace', type=Path, default=ROOT)
    p.add_argument('--workload', choices=['normal', 'heavy'], default='normal')
    p.add_argument('--timeout', type=int, default=60)
    sub = p.add_subparsers(dest='action', required=True)
    for name in ('init', 'inventory', 'pressure', 'dashboard', 'budget'):
        sub.add_parser(name)
    for name in ('status', 'resources', 'metrics', 'test', 'toolchain', 'send', 'python-check', 'exec', 'ai'):
        q = sub.add_parser(name)
        q.add_argument('nodes', nargs='*' if name == 'status' else '+', metavar='NODE')
        if name in ('send', 'python-check'):
            q.add_argument('--file', type=Path, required=True)
        if name in ('exec', 'ai'):
            group = q.add_mutually_exclusive_group(required=True)
            group.add_argument('--command')
            group.add_argument('--command-file', type=Path)
            q.add_argument('--approve')
            q.add_argument('--confirm-effects', action='store_true')
    q = sub.add_parser('run');q.add_argument('--plan', type=Path, required=True);q.add_argument('--approve');q.add_argument('--confirm-effects', action='store_true')
    q = sub.add_parser('resume');q.add_argument('--id', required=True);q.add_argument('--approve');q.add_argument('--confirm-effects', action='store_true')
    q = sub.add_parser('task');q.add_argument('--id', required=True)
    q = sub.add_parser('cancel');q.add_argument('--id', required=True)
    q = sub.add_parser('fetch');q.add_argument('nodes', nargs='*', metavar='NODE');q.add_argument('--receipt', required=True)
    a = p.parse_args(argv)
    if hasattr(a, 'nodes') and any(n not in NODES for n in a.nodes):
        p.error('未知节点；可用节点：'+', '.join(NODES))
    if not 5 <= a.timeout <= 600:
        p.error('任务时限为 5–600 秒')
    os.umask(0o077)
    root = a.workspace.resolve()
    for name in ('projects', 'shared', 'scripts', 'logs', 'reports', 'configs'):
        root.mkdir(parents=True, exist_ok=True, mode=0o700)
        safe_directory(root, name)
    if a.action == 'init':
        return 0
    if a.action == 'budget':
        print(json.dumps(resource_budget(), ensure_ascii=False, indent=2));return 0
    if a.action == 'dashboard':
        print(json.dumps(dashboard(root), ensure_ascii=False));return 0
    if a.action == 'pressure':
        print(json.dumps(pressure(), ensure_ascii=False, indent=2));return 0
    if a.action == 'inventory':
        from inventory import snapshot
        result = snapshot();save_new(root/'reports'/('inventory-'+uuid.uuid4().hex+'.json'), result)
        print(json.dumps(result, ensure_ascii=False, indent=2));return int(bool(result.get('warnings')))
    engine = backend()
    client = engine.Client()
    if a.action == 'status':
        s = client.call('status')
        nodes = [{'id': 'windows', **s['windows_worker']}] + s.get('linux_nodes', [])
        nodes = [n for n in nodes if not a.nodes or n['id'] in a.nodes]
        print(json.dumps({'nodes': nodes, 'host': pressure(), 'concurrency': s.get('concurrency'),
                          'active_tasks': [{k: t.get(k) for k in ('id', 'target', 'status')} for t in s['tasks']
                                           if t['status'] in ('pending', 'approved', 'running')]}, ensure_ascii=False, indent=2))
        return 0 if nodes and all(n.get('online') for n in nodes) else 1
    if a.action in ('task', 'cancel', 'resume', 'fetch'):
        ident = a.receipt if a.action == 'fetch' else a.id
        if not re.fullmatch('[a-f0-9]{32}', ident):
            raise ValueError('需要实际的 32 位任务或运行编号')
        if a.action in ('task', 'cancel'):
            result = client.call('task?id='+ident) if a.action == 'task' else client.call('cancel', {'id': ident})
            if a.action == 'cancel':
                end = time.monotonic()+10
                while result.get('status') not in engine.TERMINAL and time.monotonic() < end:
                    time.sleep(.5)
                    result = client.call('task?id='+ident)
                result['cancel_confirmed'] = result.get('status') == 'cancelled'
            print(json.dumps(result, ensure_ascii=False, indent=2))
            return 0 if a.action == 'task' or result.get('cancel_confirmed') else 1
        folder = SHARED/'Orchestration'/ident
        state = json.loads((folder/'state.json').read_text())
        if a.action == 'fetch':
            if a.nodes:
                actual = {v['target'] for v in state['steps'].values()}
                if not set(a.nodes) <= actual:
                    raise ValueError('记录不包含全部指定节点')
                state['steps'] = {k: v for k, v in state['steps'].items() if v['target'] in a.nodes}
            stored_plan = json.loads((folder/'plan.json').read_text())
            metadata = stored_plan.get('veltrix', {})
            if metadata.get('action') == 'send':
                for step in state['steps'].values():
                    if any(art.get('sha256') != metadata.get('input_sha256') for art in step.get('result', {}).get('artifacts', [])):
                        raise ValueError('产物与发送计划的原始摘要不一致')
            prior = root/'reports'/(ident+'.json')
            if stored_plan.get('objective') == 'Veltrix Bridge send' and not metadata and not prior.is_file():
                raise ValueError('旧发送记录缺少原始校验回执，不能认证文件往返')
            if prior.is_file():
                receipt = json.loads(prior.read_text())
                if receipt.get('action') == 'send':
                    if not receipt.get('verified'):
                        raise ValueError('发送校验未通过，停止取回')
                    for step in state['steps'].values():
                        if any(art.get('sha256') != receipt['sha256'] for art in step.get('result', {}).get('artifacts', [])):
                            raise ValueError('回传内容与原始样本不一致')
            print(json.dumps(collect(state, root), ensure_ascii=False, indent=2));return 0
        plan = json.loads((folder/'plan.json').read_text());authorize(resume_review(plan, ident), a.approve, a.confirm_effects)
        return run_plan(plan, root, 'resume', resume=ident)
    if a.action == 'run':
        plan = engine.validate(json.loads(a.plan.read_text()));plan.setdefault('workload', a.workload);authorize(plan, a.approve, a.confirm_effects)
        return run_plan(plan, root, 'run')
    nodes = list(dict.fromkeys(a.nodes))
    text = None
    if a.action in ('exec', 'ai'):
        if a.action == 'ai' and any(n != 'windows' for n in nodes):
            raise ValueError('当前虚拟机 AI 执行仅支持已配置的 Windows Codex')
        text = a.command_file.read_text() if a.command_file else a.command
    payload = None
    if a.action in ('send', 'python-check'):
        payload = selected_file(a.file, root)
        # The upload happens only after all local validation; its unique name avoids replacement.
        if a.action == 'python-check' and any(n in ('windows', 'macos-vm', 'arch') for n in nodes):
            raise ValueError('未核实这些节点具备 Python；请先查询工具')
    steps = []
    for n in nodes:
        command = metrics_probe(n) if a.action == 'metrics' else probe(n)
        if a.action == 'test':
            command = 'Write-Output "veltrix-ok"' if n == 'windows' else "printf '%s\\n' veltrix-ok"
        elif a.action == 'toolchain':
            command = ("Get-Command git,python,go,codex -ErrorAction SilentlyContinue|Select-Object Name,Source;exit 0"
                       if n == 'windows' else 'for t in git python3 cc go swift codex perl; do command -v "$t" || :; done')
        elif text is not None:
            command = text
        steps.append({'key': n, 'target': n, 'kind': 'ai' if a.action == 'ai' else 'command',
                      'text': command, 'timeout': a.timeout})
    plan = {'objective': 'Veltrix Bridge '+a.action, 'steps': steps, 'workload': a.workload}
    if text is not None:
        plan = engine.validate(plan)
        authorize(plan, a.approve, a.confirm_effects)
    if payload is not None:
        plan['veltrix'] = {'action': a.action, 'input_sha256': digest(payload)}
        uploaded = client.upload('veltrix-'+uuid.uuid4().hex+'-input', payload)
        if uploaded.get('sha256') != digest(payload) or uploaded.get('size') != len(payload):
            raise ValueError('中心上传校验不匹配，未向客体派发')
        name = uploaded['name']
        if not re.fullmatch(r'[A-Za-z0-9_.-]+', name):
            raise ValueError('中心返回了不安全的输入名称')
        for step in steps:
            step['files'] = [name]
            if a.action == 'python-check':
                step['text'] = 'python3 -I -B -c '+shlex.quote("from pathlib import Path;compile(Path('inputs/"+name+"').read_bytes(),'<input>','exec');print('syntax OK')")
            elif step['target'] == 'windows':
                step['text'] = ("$ErrorActionPreference='Stop';$p='inputs/"+name+"';"
                                "if((Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash.ToLower() -ne '"+digest(payload)+"'){exit 1};"
                                "[IO.File]::Copy((Join-Path (Get-Location) $p),(Join-Path (Get-Location) 'outputs/payload'),$false)")
            else:
                step['text'] = 'set -eu; test ! -e outputs/payload; cp -n '+shlex.quote('inputs/'+name)+' outputs/payload; '
                step['text'] += ('shasum -a 256' if step['target'] == 'macos-vm' else 'sha256sum')+' outputs/payload'
    return run_plan(plan, root, a.action, {'sha256': digest(payload)} if payload is not None else None)


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, RuntimeError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
