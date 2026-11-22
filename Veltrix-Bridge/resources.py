#!/usr/bin/env python3
"""VELTRIX 资源与配额监控 —— 内存 + swap + 磁盘 + VM + AI 调用统计。

并发闸门不再只看 free%，而是综合 free% 与 swap 使用率：
  score = (free<10 → +2, free<25 → +1) + (swap>75% → +2, swap>50% → +1)
  score>=3 → critical(并=1, 排队) ; score>=1 → warn(并=2) ; 否则 ok(并=3)

CLI：
  resources.py pressure
  resources.py gate
  resources.py snapshot
  resources.py usage
"""
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

TASKS = Path.home() / 'Veltrix-Workspace' / 'reports' / 'tri-ai'


def _run(args):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=15).stdout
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
    """按日聚合 AI 调用：{day: {provider: count}}。"""
    from datetime import datetime, timedelta, timezone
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
    """可释放资源建议：清理隔离工作区、旧任务记录，以及 swap 偏高的提示。"""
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
                            'hint': '可关闭闲置 VM（UTM 里逐台停止）以释放内存'})
    return {'suggestions': suggestions, 'count': len(suggestions)}


def pressure():
    free = memory_free()
    swap_info = swap()
    swap_pct = swap_info.get('used_percent')
    score = 0
    if free is None:
        free_note = '无法读取内存压力'
    else:
        free_note = '内存空闲 %d%%' % free
        if free < 10:
            score += 3
        elif free < 25:
            score += 1
    if swap_pct is None:
        swap_note = '无法读取 swap'
    else:
        swap_note = 'swap 已用 %.0f%%' % swap_pct
        if swap_pct > 90:
            score += 2
        elif swap_pct > 75:
            score += 1
    if score >= 3:
        level, parallelism = 'critical', 1
    elif score >= 1:
        level, parallelism = 'warn', 2
    else:
        level, parallelism = 'ok', 3
    return {'free_percent': free, 'swap_percent': swap_pct, 'score': score,
            'level': level, 'parallelism': parallelism,
            'reason': free_note + '，' + swap_note}


def gate():
    state = pressure()
    return {'allow_new_tasks': state['level'] != 'critical',
            'parallelism': state['parallelism'], 'state': state}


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
