#!/usr/bin/env python3
"""夜行 E3 · 八节点动态计算资源画像与匹配。

原则：提高有效产出，不强制拉起全部 VM；门禁 allow_vm_start=false 时只使用已在线/主机。
先验仅冷启动；成败与延迟来自真实探测/执行。
"""
from __future__ import annotations

import json
import re
import shutil
import time
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
LEARNING = ROOT / 'aos' / 'goals' / 'learning.json'
ARTIFACTS = ROOT / 'aos' / 'artifacts' / 'nodes'

# 节点能力维度（夜行 E3）
CAPS = (
    'build_speed',       # 构建速度
    'test_speed',        # 测试速度
    'toolchain',         # 工具链完整度
    'network',           # 网络可靠性
    'memory_efficiency', # 内存消耗（越高=更省）
    'boot_cost',         # 启动成本（越高=启动越便宜/已在线）
    'gui',               # 图形界面能力
    'arch_compat',       # 架构兼容性
    'success_rate',      # 历史成功率
)

# 任务类型 → 节点能力权重
TASK_WEIGHTS = {
    'build': {'build_speed': 3, 'toolchain': 2, 'arch_compat': 2, 'memory_efficiency': 1},
    'test': {'test_speed': 3, 'toolchain': 2, 'success_rate': 1},
    'gui': {'gui': 3, 'arch_compat': 1, 'boot_cost': 1},
    'linux': {'arch_compat': 3, 'network': 2, 'toolchain': 1},
    'windows': {'arch_compat': 3, 'gui': 1, 'network': 1},
    'darwin': {'arch_compat': 3, 'gui': 2, 'toolchain': 1},
    'ops': {'network': 3, 'boot_cost': 2, 'success_rate': 1, 'memory_efficiency': 1},
    'light': {'boot_cost': 3, 'memory_efficiency': 2, 'network': 1},  # 优先主机/已在线
    'general': {'success_rate': 2, 'network': 1, 'boot_cost': 1},
}

FAMILY = {
    'mac': 'darwin', 'macos-vm': 'darwin',
    'windows': 'windows',
    'ubuntu': 'linux', 'fedora': 'linux', 'opensuse': 'linux', 'arch': 'linux', 'debian': 'linux',
}

# 冷启动先验（非实测）
PRIORS = {
    'mac': {
        'build_speed': 0.75, 'test_speed': 0.7, 'toolchain': 0.85, 'network': 0.9,
        'memory_efficiency': 0.55, 'boot_cost': 0.95, 'gui': 0.8, 'arch_compat': 0.9, 'success_rate': 0.8,
    },
    'macos-vm': {
        'build_speed': 0.55, 'test_speed': 0.55, 'toolchain': 0.7, 'network': 0.6,
        'memory_efficiency': 0.35, 'boot_cost': 0.25, 'gui': 0.75, 'arch_compat': 0.85, 'success_rate': 0.55,
    },
    'windows': {
        'build_speed': 0.6, 'test_speed': 0.55, 'toolchain': 0.7, 'network': 0.65,
        'memory_efficiency': 0.4, 'boot_cost': 0.3, 'gui': 0.85, 'arch_compat': 0.8, 'success_rate': 0.55,
    },
    'ubuntu': {
        'build_speed': 0.7, 'test_speed': 0.7, 'toolchain': 0.8, 'network': 0.65,
        'memory_efficiency': 0.5, 'boot_cost': 0.35, 'gui': 0.4, 'arch_compat': 0.85, 'success_rate': 0.6,
    },
    'debian': {
        'build_speed': 0.65, 'test_speed': 0.65, 'toolchain': 0.75, 'network': 0.55,
        'memory_efficiency': 0.55, 'boot_cost': 0.35, 'gui': 0.25, 'arch_compat': 0.8, 'success_rate': 0.55,
    },
    'fedora': {
        'build_speed': 0.65, 'test_speed': 0.65, 'toolchain': 0.75, 'network': 0.6,
        'memory_efficiency': 0.45, 'boot_cost': 0.3, 'gui': 0.45, 'arch_compat': 0.8, 'success_rate': 0.55,
    },
    'opensuse': {
        'build_speed': 0.55, 'test_speed': 0.55, 'toolchain': 0.65, 'network': 0.55,
        'memory_efficiency': 0.45, 'boot_cost': 0.3, 'gui': 0.4, 'arch_compat': 0.75, 'success_rate': 0.5,
    },
    'arch': {
        'build_speed': 0.6, 'test_speed': 0.6, 'toolchain': 0.7, 'network': 0.55,
        'memory_efficiency': 0.5, 'boot_cost': 0.3, 'gui': 0.35, 'arch_compat': 0.75, 'success_rate': 0.5,
    },
}


def classify_node_task(text: str, intent: str | None = None) -> str:
    t = (text or '') + ' ' + (intent or '')
    rules = [
        (r'GUI|界面|像素|截图|Win\s*QA', 'gui'),
        (r'编译|构建|build|py_compile|swift\s*build', 'build'),
        (r'测试|pytest|验收', 'test'),
        (r'Windows|powershell|Win32', 'windows'),
        (r'macos-vm|Darwin|Xcode|MedCore\.app', 'darwin'),
        (r'Debian|ubuntu|fedora|opensuse|arch|Linux|ELF', 'linux'),
        (r'只读|巡检|轻量|资源|swap', 'light'),
        (r'SSH|节点|运维|网络', 'ops'),
    ]
    for pat, kind in rules:
        if re.search(pat, t, re.I):
            return kind
    if intent in ('diagnose', 'netcheck', 'logcheck'):
        return 'ops'
    if intent in ('test',):
        return 'test'
    return 'general'


def _empty() -> dict:
    return {c: {'ok': 0, 'fail': 0, 'latency_ms_sum': 0, 'n_latency': 0} for c in CAPS}


def load_profiles() -> dict:
    if LEARNING.is_file():
        try:
            return json.loads(LEARNING.read_text(encoding='utf-8')).get('node_profiles') or {}
        except (OSError, ValueError):
            pass
    return {}


def save_profiles(profiles: dict) -> None:
    doc = {}
    if LEARNING.is_file():
        try:
            doc = json.loads(LEARNING.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            doc = {}
    from datetime import datetime, timezone
    doc['node_profiles'] = profiles
    doc['updated_at'] = datetime.now(timezone.utc).isoformat()
    LEARNING.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = LEARNING.with_suffix('.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(LEARNING)


def ensure_profile(nid: str) -> dict:
    profiles = load_profiles()
    row = profiles.get(nid) or {'capabilities': _empty(), 'family': FAMILY.get(nid), 'prior_only': True}
    caps = row.setdefault('capabilities', _empty())
    for c in CAPS:
        caps.setdefault(c, {'ok': 0, 'fail': 0, 'latency_ms_sum': 0, 'n_latency': 0})
    row['family'] = FAMILY.get(nid)
    profiles[nid] = row
    save_profiles(profiles)
    return row


def record_capability(nid: str, capability: str, ok: bool, latency_ms: float | None = None) -> None:
    if capability not in CAPS:
        capability = 'success_rate'
    profiles = load_profiles()
    row = profiles.setdefault(nid, {'capabilities': _empty(), 'family': FAMILY.get(nid)})
    caps = row.setdefault('capabilities', _empty())
    cell = caps.setdefault(capability, {'ok': 0, 'fail': 0, 'latency_ms_sum': 0, 'n_latency': 0})
    cell['ok' if ok else 'fail'] += 1
    if latency_ms is not None:
        cell['latency_ms_sum'] = cell.get('latency_ms_sum', 0) + float(latency_ms)
        cell['n_latency'] = cell.get('n_latency', 0) + 1
    sc = caps.setdefault('success_rate', {'ok': 0, 'fail': 0, 'latency_ms_sum': 0, 'n_latency': 0})
    sc['ok' if ok else 'fail'] += 1
    # 在线执行成功 → boot_cost 记高（已在线便宜）
    if ok and capability in ('network', 'success_rate'):
        bc = caps.setdefault('boot_cost', {'ok': 0, 'fail': 0, 'latency_ms_sum': 0, 'n_latency': 0})
        bc['ok'] += 1
    row['prior_only'] = False
    profiles[nid] = row
    save_profiles(profiles)


def capability_score(nid: str, capability: str) -> tuple[float, int, bool]:
    profiles = load_profiles()
    cell = ((profiles.get(nid) or {}).get('capabilities') or {}).get(capability) or {}
    ok, fail = cell.get('ok', 0), cell.get('fail', 0)
    total = ok + fail
    empirical = (ok / total) if total else None
    prior = (PRIORS.get(nid) or {}).get(capability, 0.5)
    if empirical is None:
        return prior, 0, True
    w = min(1.0, total / 8.0)
    return w * empirical + (1 - w) * prior, total, False


def score_node(nid: str, task_type: str, *, online: bool, allow_vm_start: bool) -> dict:
    weights = TASK_WEIGHTS.get(task_type) or TASK_WEIGHTS['general']
    # 家族硬过滤：任务要 linux 时 darwin/windows 降权而非硬删（留给 preferred 约束）
    family = FAMILY.get(nid, 'unknown')
    family_penalty = 0.0
    if task_type == 'linux' and family != 'linux':
        family_penalty = 0.45
    if task_type == 'windows' and family != 'windows':
        family_penalty = 0.45
    if task_type == 'darwin' and family != 'darwin':
        family_penalty = 0.4
    if task_type == 'gui' and nid not in ('windows', 'macos-vm', 'mac'):
        family_penalty = 0.35
    # 未在线：除非允许启 VM，否则大幅降权（不假装可用）
    offline_penalty = 0.0
    if not online:
        offline_penalty = 0.15 if allow_vm_start else 0.7
    total_w = sum(weights.values()) or 1.0
    acc = 0.0
    samples = 0
    mixed = False
    detail = {}
    for cap, w in weights.items():
        s, n, prior = capability_score(nid, cap)
        acc += s * w
        samples += n
        mixed = mixed or prior
        detail[cap] = {'score': round(s, 3), 'n': n, 'prior': prior}
    score = acc / total_w - family_penalty - offline_penalty
    # light 任务强偏 mac（已在线主机）
    if task_type == 'light' and nid == 'mac' and online:
        score += 0.15
    return {
        'node': nid,
        'family': family,
        'online': online,
        'task_type': task_type,
        'score': round(score, 4),
        'samples': samples,
        'mixed_prior': mixed,
        'penalties': {'family': family_penalty, 'offline': offline_penalty},
        'detail': detail,
    }


def match_nodes(task_type: str, pool_nodes: list[dict], *, preferred: list[str] | None = None,
                gate: dict | None = None, pipeline: bool = False) -> dict:
    """按画像排序；不启停 VM。pipeline=True 时返回多节点流水线席位（仅已在线）。"""
    if gate is None:
        try:
            import resources
            gate = resources.gate()
        except Exception:  # noqa: BLE001
            gate = {'allow_vm_start': False}
    allow_vm = bool(gate.get('allow_vm_start'))
    online_map = {n['id']: bool(n.get('online')) for n in pool_nodes if n.get('id')}
    preferred = list(preferred or [])
    # 候选：首选∩在线 优先；否则全部已知节点（含离线，靠惩罚）
    ids = list(online_map.keys()) or list(PRIORS.keys())
    if preferred:
        pref_online = [i for i in preferred if online_map.get(i)]
        candidates = pref_online if pref_online else [i for i in preferred if i in ids] or ids
    else:
        candidates = ids
    ranked = [score_node(i, task_type, online=online_map.get(i, False), allow_vm_start=allow_vm)
              for i in candidates]
    ranked.sort(key=lambda r: (r['score'], r['online'], r['samples']), reverse=True)
    # 轻量任务：若 mac 在线，强制优先（提高有效产出、降占用）
    if task_type == 'light' and online_map.get('mac'):
        ranked = [r for r in ranked if r['node'] == 'mac'] + [r for r in ranked if r['node'] != 'mac']
    # 家族硬优先：linux/windows/darwin 任务在有对应在线节点时不选错家族
    family_need = {'linux': 'linux', 'windows': 'windows', 'darwin': 'darwin'}.get(task_type)
    primary = None
    for r in ranked:
        if not r['online']:
            continue
        if family_need and r.get('family') != family_need:
            continue
        primary = r['node']
        break
    if primary is None:
        for r in ranked:
            if r['online']:
                primary = r['node']
                break
    if primary is None and ranked:
        # 无在线：退回 mac 标记（由上层降级/报障碍，不强启）
        primary = 'mac' if online_map.get('mac') else ranked[0]['node']
    pipeline_nodes = []
    if pipeline:
        for r in ranked:
            if r['online'] and r['node'] not in pipeline_nodes:
                pipeline_nodes.append(r['node'])
            if len(pipeline_nodes) >= 3:
                break
    return {
        'task_type': task_type,
        'primary': primary,
        'pipeline': pipeline_nodes,
        'allow_vm_start': allow_vm,
        'ranked': ranked,
        'note': 'online_only_selection' if not allow_vm else 'vm_start_allowed_but_not_auto',
    }


def migrate_on_failure(failed_node: str, task_type: str, pool_nodes: list[dict],
                       preferred: list[str] | None = None, gate: dict | None = None) -> dict:
    """故障降级：排除失败节点，重选在线节点。"""
    filtered = [n for n in pool_nodes if n.get('id') != failed_node]
    match = match_nodes(task_type, filtered, preferred=preferred, gate=gate)
    return {'from': failed_node, 'to': match.get('primary'), 'match': match}


def return_artifact(node: str, local_path: Path, label: str = 'artifact') -> dict:
    """构建产物回传：复制到 aos/artifacts/nodes/<node>/（本机路径；远程需先经 hub 拉回）。"""
    ARTIFACTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    dest_dir = ARTIFACTS / node
    dest_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    if not local_path.is_file():
        return {'ok': False, 'error': 'missing_local', 'path': str(local_path)}
    dest = dest_dir / ('%s-%s%s' % (label, int(time.time()), local_path.suffix or '.bin'))
    shutil.copy2(local_path, dest)
    return {'ok': True, 'node': node, 'src': str(local_path), 'dest': str(dest)}


def profiles_snapshot() -> dict:
    out = {}
    for nid in PRIORS:
        ensure_profile(nid)
        caps = {}
        for c in CAPS:
            s, n, prior = capability_score(nid, c)
            caps[c] = {'score': round(s, 3), 'n': n, 'prior': prior}
        out[nid] = {'family': FAMILY.get(nid), 'capabilities': caps}
    return {'schema': 'veltrix.aos.node_profiles/v1', 'nodes': out}


if __name__ == '__main__':
    print(json.dumps(profiles_snapshot(), ensure_ascii=False, indent=2))
