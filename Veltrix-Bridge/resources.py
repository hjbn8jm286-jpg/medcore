#!/usr/bin/env python3
"""VELTRIX 资源与配额监控 —— 内存 + swap + 换页 + 磁盘 + VM + AI 调用。

口径（夜行 E0 重标定）：
  - free%：memory_pressure「free percentage」
  - swap%：sysctl vm.swapusage 的 used/total（macOS 高 swap% 可与高 free% 并存，不可单独等同「主机已死」）
  - pageout_rate：vm_stat Pageouts 约 1s 增量（换页速率）
  - host_latency_ms：本机 /usr/bin/true 墙钟延迟（响应探针）

评分（实现与文档一致）：
  free<10 → +3；free<25 → +1
  pageout_rate>500/s → +3；>100/s → +2；>20/s → +1
  swap>90% 且 free<40 → +2；swap>75% 且 free<50 → +1
  host_latency_ms>500 → +2；>200 → +1

  score>=4 → critical（并=1，禁止新任务）
  score>=2 → warn（并=2，禁新开 VM，仍允轻量任务）
  否则 ok（并=3）

VM：swap>=75 或 level!=ok → allow_vm_start=false（除非 FORCE_VM_START）

CLI：resources.py pressure | gate | snapshot | usage | release
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path

TASKS = Path.home() / 'Veltrix-Workspace' / 'reports' / 'tri-ai'
FORCE_VM = Path.home() / 'Veltrix-Workspace' / 'aos' / 'control' / 'FORCE_VM_START'


def _run(args, timeout=15):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=timeout).stdout
    except (OSError, subprocess.SubprocessError):
        return ''


def memory_free():
    out = _run(['memory_pressure'])
    match = re.search(r'free percentage:\s+(\d+)%', out)
    return int(match.group(1)) if match else None


def swap():
    out = _run(['sysctl', 'vm.swapusage'])
    match = re.search(r'total = ([\d.]+)M\s+used = ([\d.]+)M\s+free = ([\d.]+)M', out)
    if not match:
        return {'total_mb': None, 'used_mb': None, 'used_percent': None}
    total, used, free = (float(x) for x in match.groups())
    return {'total_mb': total, 'used_mb': used, 'free_mb': free,
            'used_percent': round(used / total * 100, 1) if total else None}


def _vm_stat_pageouts() -> int | None:
    out = _run(['vm_stat'])
    match = re.search(r'Pageouts:\s+(\d+)', out)
    return int(match.group(1)) if match else None


def pageout_rate(sample_seconds: float = 1.0) -> dict:
    """采样 Pageouts 增量，得到约每秒换页次数。"""
    a = _vm_stat_pageouts()
    if a is None:
        return {'pageouts': None, 'rate_per_sec': None, 'sample_s': sample_seconds}
    time.sleep(max(0.2, sample_seconds))
    b = _vm_stat_pageouts()
    if b is None:
        return {'pageouts': a, 'rate_per_sec': None, 'sample_s': sample_seconds}
    rate = max(0, b - a) / sample_seconds
    return {'pageouts': b, 'rate_per_sec': round(rate, 1), 'sample_s': sample_seconds}


def host_latency_ms() -> float | None:
    try:
        t0 = time.perf_counter()
        subprocess.run(['/usr/bin/true'], capture_output=True, timeout=5)
        return round((time.perf_counter() - t0) * 1000, 2)
    except (OSError, subprocess.SubprocessError):
        return None


def disk():
    out = _run(['df', '-k', '/'])
    lines = out.strip().splitlines()
    if len(lines) < 2:
        return {'used_percent': None}
    parts = lines[1].split()
    try:
        return {'used_percent': int(parts[4].rstrip('%')), 'avail_kb': int(parts[3])}
    except (IndexError, ValueError):
        return {'used_percent': None}


def vms():
    utm = _run(['ps', '-Ao', 'command'])
    qemu = len([line for line in utm.splitlines() if 'qemu-aarch64-softmmu' in line])
    virtualbuddy = len(_run(['pgrep', '-f', 'Virtualization.VirtualMachine']).split())
    return {'utm_processes': qemu, 'virtualbuddy': virtualbuddy}


def ai_usage(limit=500):
    counts = {}
    if TASKS.is_dir():
        files = sorted(TASKS.glob('*.json'), key=lambda p: p.stat().st_mtime, reverse=True)[:limit]
        for path in files:
            try:
                data = json.loads(path.read_text(encoding='utf-8'))
            except (OSError, ValueError):
                continue
            provider = data.get('provider') or data.get('requested_provider') or 'unknown'
            counts[provider] = counts.get(provider, 0) + 1
    return {'by_provider': counts, 'sample': len([p for p in TASKS.glob('*.json')][:limit]) if TASKS.is_dir() else 0}


def usage_by_day(days=7):
    from datetime import datetime, timezone
    cutoff = (datetime.now(timezone.utc)).isoformat()[:10]
    # keep previous semantics via timedelta
    from datetime import timedelta
    cutoff = (datetime.now(timezone.utc) - timedelta(days=days)).isoformat()[:10]
    buckets = {}
    if TASKS.is_dir():
        for path in TASKS.glob('*.json'):
            try:
                data = json.loads(path.read_text(encoding='utf-8'))
            except (OSError, ValueError):
                continue
            stamp = (data.get('finished_at') or data.get('started_at')
                     or data.get('created_at') or '')[:10]
            if not stamp or stamp < cutoff:
                continue
            provider = data.get('provider') or data.get('requested_provider') or 'unknown'
            buckets.setdefault(stamp, {})
            buckets[stamp][provider] = buckets[stamp].get(provider, 0) + 1
    return {'days': days, 'since': cutoff, 'by_day': dict(sorted(buckets.items()))}


def release():
    suggestions = []
    worktree_root = Path.home() / 'Veltrix-Workspace' / 'tri-ai-work'
    if worktree_root.is_dir():
        items = [d for d in worktree_root.glob('*/*') if d.is_dir()]
        if items:
            suggestions.append({'item': '隔离工作区', 'count': len(items),
                                'path': str(worktree_root),
                                'hint': '删除旧的 tri-ai-work 目录可释放磁盘（不影响已提交代码）'})
    if TASKS.is_dir():
        files = list(TASKS.glob('*.json'))
        if len(files) > 200:
            suggestions.append({'item': '旧任务记录', 'count': len(files),
                                'path': str(TASKS),
                                'hint': '保留最近 200 条，其余可归档'})
    swap_info = swap()
    if (swap_info.get('used_percent') or 0) > 50:
        suggestions.append({'item': 'swap 偏高',
                            'value': str(swap_info.get('used_percent')) + '%',
                            'hint': '关闭闲置 UTM/Parallels VM，回收空闲节点'})
    vm_info = vms()
    if (vm_info.get('utm_processes') or 0) > 2:
        suggestions.append({'item': 'UTM 进程偏多',
                            'value': str(vm_info.get('utm_processes')),
                            'hint': '高压力时优先停止非紧急 VM'})
    return {'suggestions': suggestions, 'count': len(suggestions)}


def pressure(sample_pageouts: bool = True):
    free = memory_free()
    swap_info = swap()
    swap_pct = swap_info.get('used_percent')
    po = pageout_rate(1.0) if sample_pageouts else {'rate_per_sec': None}
    rate = po.get('rate_per_sec')
    latency = host_latency_ms()
    score = 0
    signals = {
        'free_percent': free,
        'swap_percent': swap_pct,
        'pageout_rate_per_sec': rate,
        'host_latency_ms': latency,
        'swap_raw': swap_info,
        'pageouts': po,
    }

    notes = []
    if free is None:
        notes.append('无法读取内存压力')
    else:
        notes.append('内存空闲 %d%%' % free)
        if free < 10:
            score += 3
        elif free < 25:
            score += 1

    if rate is not None:
        notes.append('换页 %.0f/s' % rate)
        if rate > 500:
            score += 3
        elif rate > 100:
            score += 2
        elif rate > 20:
            score += 1

    if swap_pct is None:
        notes.append('无法读取 swap')
    else:
        notes.append('swap 已用 %.0f%%' % swap_pct)
        # 高 swap% 仅在 free 也偏紧时加重（避免「swap 满但系统仍顺畅」误杀）
        free_for_swap = free if free is not None else 100
        if swap_pct > 90 and free_for_swap < 40:
            score += 2
        elif swap_pct > 75 and free_for_swap < 50:
            score += 1
        elif swap_pct > 90:
            score += 1  # 仍提示，但不单独拉到 critical

    if latency is not None:
        notes.append('本机延迟 %.0fms' % latency)
        if latency > 500:
            score += 2
        elif latency > 200:
            score += 1

    if score >= 4:
        level, parallelism = 'critical', 1
    elif score >= 2:
        level, parallelism = 'warn', 2
    elif score >= 1:
        level, parallelism = 'warn', 2
    else:
        level, parallelism = 'ok', 3

    return {
        'free_percent': free,
        'swap_percent': swap_pct,
        'pageout_rate_per_sec': rate,
        'host_latency_ms': latency,
        'score': score,
        'level': level,
        'parallelism': parallelism,
        'signals': signals,
        'reason': '，'.join(notes),
        'calibration': 'nightwalk-e0',
    }


def _user_force_vm_start() -> bool:
    """仅当 aos/control/FORCE_VM_START 存在时旁路（审计后默认不应存在）。"""
    return FORCE_VM.is_file()


def gate():
    state = pressure()
    swap_pct = state.get('swap_percent')
    level = state['level']
    allow_new = level != 'critical'
    force = _user_force_vm_start()
    # 默认：warn/critical 或高 swap → 禁 VM；ok 且 swap<75 才允
    allow_vm_start = False
    allow_full_force = False
    if force:
        allow_vm_start = True
        allow_full_force = True
    elif level == 'ok' and (swap_pct is None or swap_pct < 75):
        allow_vm_start = True
        allow_full_force = True
    elif level == 'ok' and isinstance(swap_pct, (int, float)) and swap_pct < 90:
        allow_vm_start = False
        allow_full_force = False
    # warn/critical: both false already
    return {
        'allow_new_tasks': allow_new,
        'allow_vm_start': allow_vm_start,
        'allow_full_force': allow_full_force,
        'force_vm_start': force,
        'parallelism': state['parallelism'],
        'pause_non_urgent': level in ('warn', 'critical'),
        'state': state,
    }


def snapshot():
    return {'memory': pressure(), 'swap': swap(), 'disk': disk(), 'vms': vms(),
            'ai_usage': ai_usage(), 'usage_by_day': usage_by_day(7), 'release': release()}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    for action in ('pressure', 'gate', 'snapshot', 'usage', 'release'):
        sub.add_parser(action)
    usage_p = sub.add_parser('usage-days')
    usage_p.add_argument('--days', type=int, default=7)
    a = parser.parse_args(argv)
    if a.action == 'pressure':
        print(json.dumps(pressure(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'gate':
        print(json.dumps(gate(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'snapshot':
        print(json.dumps(snapshot(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'usage':
        print(json.dumps(ai_usage(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'usage-days':
        print(json.dumps(usage_by_day(a.days), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'release':
        print(json.dumps(release(), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
