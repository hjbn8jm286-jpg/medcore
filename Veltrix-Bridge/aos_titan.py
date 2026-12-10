#!/usr/bin/env python3
"""VELTRIX TITAN 门面 · 黑豹计划 — 复杂工程编排入口。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
BUDGET = ROOT / 'aos' / 'titan' / 'budget.json'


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


def default_budget() -> dict:
    if BUDGET.is_file():
        try:
            return json.loads(BUDGET.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            pass
    b = {
        'time_hours': 40,
        'ai_calls': 200,
        'token_budget_observe': 2_000_000,
        'cost_usd_cap': None,  # 付费上限需用户设定
        'node_runtime_hours': 8,
        'concurrency': 2,
        'retries': 3,
        'updated_at': now(),
    }
    _write(BUDGET, b)
    return b


def resource_gate() -> dict:
    """结合主机压力，不得为并发突破门禁。"""
    try:
        import resources
        snap = resources.snapshot()
        mem = (snap.get('memory') or snap) if isinstance(snap, dict) else {}
        level = mem.get('level') or snap.get('level')
        parallelism = mem.get('parallelism') or 1
        return {
            'ok': True,
            'level': level,
            'parallelism': parallelism,
            'allow_vm_start': parallelism >= 2 and level not in ('critical', 'dead'),
            'snapshot_keys': list(mem)[:8] if isinstance(mem, dict) else [],
        }
    except Exception as e:
        return {'ok': False, 'error': str(e)[:160], 'parallelism': 1, 'allow_vm_start': False}


def node_roles_default() -> dict:
    return {
        'macos_host': '中央控制及苹果生态',
        'macos_vm': '独立环境验证',
        'windows11_arm64': 'Windows 开发与兼容',
        'ubuntu_arm64': '通用 Linux / 后端',
        'fedora_kde_arm64': 'Linux 图形应用测试',
        'opensuse_arm64': '滚动发行版兼容',
        'arch_arm64': '轻量后台',
        'debian_x86_64': 'x64 Linux 验证',
        'note': '默认定位；实际任务动态调度，受 resource_gate 约束',
    }


def handle_complex(text: str, *, source: str = 'local') -> dict:
    """复杂工程 NL 入口（由 Nexus 转发）。"""
    t = (text or '').strip()
    out = {'ok': True, 'source': source, 'at': now(), 'text': t}

    if re.search(r'开发一个新的软件|从零开发|给我开发', t):
        from aos_titan_factory import build_mini_software
        name = 'TitanNotes'
        m = re.search(r'开发一个(.+?)(?:。|$|，)', t)
        if m:
            name = m.group(1).strip()[:40] or name
        # 防重复
        try:
            from aos_nexus_features import anti_duplication_gate
            gate = anti_duplication_gate('veltrix-aos', t)
            if gate.get('decision') == 'reuse' and 'Goal Engine' in (gate.get('reason') or ''):
                pass  # 不相关则继续
            if gate.get('decision') == 'reuse' and re.search(r'notes|笔记', t, re.I):
                out['reply'] = f'防重复：{gate.get("reason")}。优先复用/升级。'
                out['gate'] = gate
                return out
        except Exception:
            pass
        r = build_mini_software(name, t)
        run = r.get('run') or {}
        out['reply'] = (
            f"已启动软件工厂「{run.get('name')}」\n"
            f"状态：{run.get('status')}\n"
            f"步骤：{(run.get('progress') or {}).get('steps_done')}/"
            f"{(run.get('progress') or {}).get('steps_total')}\n"
            f"目录：{run.get('workdir')}\n"
            f"正式对外发布仍需你批准。"
        )
        out['result'] = {'id': run.get('id'), 'status': run.get('status'), 'workdir': run.get('workdir')}
        return out

    if re.search(r'底层架构|重新设计|架构改造|迁移', t):
        from aos_titan_goal import plan_strategy
        from aos_titan_migrate import run_isolated_refactor
        eng = plan_strategy(t)
        bridge = Path(__file__).resolve().parent
        # 小范围隔离：用 titan sandbox 或 bridge 子集演示真实流程
        demo = ROOT / 'aos' / 'titan' / 'sandbox' / 'refactor-demo'
        demo.mkdir(parents=True, exist_ok=True)
        (demo / 'sample.py').write_text('VALUE = 1\n', encoding='utf-8')
        mig = run_isolated_refactor('isolated-refactor', str(demo))
        out['reply'] = (
            f"已规划架构工程 {eng['engine']['id']}\n"
            f"隔离迁移实验 {mig['run']['id']} 状态：{mig['run']['status']}\n"
            f"源树保护 / 合并需审批：是"
        )
        out['engine'] = eng['engine']['id']
        out['migrate'] = mig['run']['id']
        return out

    if re.search(r'三个 AI|联合|攻坚|最难', t):
        from aos_titan_deep import start_siege
        from aos_titan_team import form_team
        pid = 'titan-siege'
        team = form_team(pid, phase='siege')
        siege = start_siege(t, project_id=pid, evidence={'symptoms': [t[:200]]})
        out['reply'] = (
            f"已组建攻坚团队 {team['team']['id']}\n"
            f"角色：{json.dumps(team['team']['roles'], ensure_ascii=False)}\n"
            f"攻坚案 {siege['siege']['id']} 已进入八层流程（禁无限重试）"
        )
        return out

    if re.search(r'哪些功能没有完成|还剩|距离正式发布|工程进度|继续推进这个项目', t):
        from aos_titan_goal import list_engines, resume
        engines = list_engines(limit=5)
        if not engines:
            # create plan then report
            from aos_titan_goal import plan_strategy
            eng = plan_strategy(t if len(t) > 8 else '继续推进 TITAN 工程')
            engines = [eng['engine']]
        lines = ['📊 TITAN 工程进度（按里程碑/任务，非虚构%）', '']
        for e in engines[:3]:
            pr = e.get('progress') or {}
            lines.append(f"· {e.get('id')}: {e.get('objective', '')[:60]}")
            lines.append(
                f"  里程碑 {pr.get('milestones_done', 0)}/{pr.get('milestones_total', 0)} · "
                f"任务 {pr.get('tasks_done', 0)}/{pr.get('tasks_total', 0)} · 状态 {e.get('status')}"
            )
            ready = e.get('parallel_ready') or resume(e['id']).get('ready') or []
            if ready:
                lines.append(f"  下一步：{ready[0].get('title')}")
        out['reply'] = '\n'.join(lines)
        return out

    if re.search(r'让\s*codex\s*接手|最难的部分', t, re.I):
        from aos_nexus_handoff import create_pack
        r = create_pack(
            from_agent='cursor', to_agent='codex', project_id='titan',
            user_request=t, goal='接手 TITAN 最难部分',
            done=['计划已建立'], remaining=['攻坚实现', '独立验收'],
            cwd=str(Path(__file__).resolve().parent),
            next_steps=['读交接包', '加载 titan engine', '攻坚'],
            acceptance=['不重复已完成', '更新共享状态'],
        )
        out['reply'] = f"已生成 TITAN 交接包 {r.get('pack', {}).get('id')}：cursor → codex"
        return out

    # default: treat as complex strategy plan
    from aos_titan_goal import plan_strategy, classify_complexity
    cls = classify_complexity(t)
    if cls['kind'] == 'simple':
        out['reply'] = None  # let nexus fall through
        out['ok'] = False
        out['fallback'] = 'nexus_simple'
        return out
    eng = plan_strategy(t)
    e = eng['engine']
    out['reply'] = (
        f"已创建 TITAN 复杂工程 {e['id']}\n"
        f"复杂度：{cls['kind']} (score={cls['score']})\n"
        f"里程碑数：{sum(1 for n in e['nodes'].values() if n['level']=='milestone')}\n"
        f"说「工程进度」可查看；说「继续推进这个项目」可恢复。"
    )
    out['engine_id'] = e['id']
    return out


def bootstrap() -> dict:
    default_budget()
    from aos_nexus_features import upsert
    for name, desc, mod in [
        ('TITAN Complex Goal', '战略目标层级与 DAG', 'aos_titan_goal.py'),
        ('TITAN Architecture Intelligence', '架构与依赖分析', 'aos_titan_arch.py'),
        ('TITAN Software Factory', '自主软件研发生命周期', 'aos_titan_factory.py'),
        ('TITAN Deep Engineering', '八层攻坚', 'aos_titan_deep.py'),
        ('TITAN Engineering Graph', '工程知识图谱', 'aos_titan_graph.py'),
        ('TITAN Migration', '隔离架构改造', 'aos_titan_migrate.py'),
        ('TITAN Self Engineering', '自身隔离升级', 'aos_titan_self.py'),
    ]:
        upsert('veltrix-aos', name=name, description=desc, module=mod,
               files=[mod], status='implemented', requirement_source='黑豹 TITAN')
    return {'ok': True, 'budget': default_budget(), 'nodes': node_roles_default(),
            'resource_gate': resource_gate()}


if __name__ == '__main__':
    import sys
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'bootstrap'
    if cmd == 'bootstrap':
        print(json.dumps(bootstrap(), ensure_ascii=False, indent=2))
    else:
        print(json.dumps(handle_complex(' '.join(sys.argv[1:])), ensure_ascii=False, indent=2))
