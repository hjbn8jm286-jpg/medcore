#!/usr/bin/env python3
"""VITALIS V7 · 肾：核心储备、低水位与恢复能力（复用 cost/phoenix/git_guard/longrun）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def snapshot() -> dict:
    out = {'schema': 'veltrix.vitalis.kidney/v1', 'at': now(), 'low_water': False}
    try:
        import aos_cost
        c = aos_cost.snapshot()
        out['cost'] = c
        # 低水位：门禁已接近拦截
        g = aos_cost.gate_ai_task()
        out['cost_gate'] = g
        if g.get('ok') is False:
            out['low_water'] = True
            out['low_water_reason'] = g.get('reason') or 'cost_gate'
    except Exception as e:
        out['cost_error'] = str(e)[:120]
    try:
        import resources
        p = resources.pressure(sample_pageouts=False)
        out['pressure'] = {'level': p.get('level'), 'score': p.get('score')}
        if p.get('level') == 'critical':
            out['low_water'] = True
            out['low_water_reason'] = 'host_critical'
    except Exception as e:
        out['pressure_error'] = str(e)[:80]
    try:
        import phoenix
        if hasattr(phoenix, 'probe_snapshots'):
            out['phoenix'] = phoenix.probe_snapshots()
        elif hasattr(phoenix, 'status'):
            out['phoenix'] = phoenix.status()
        else:
            out['phoenix'] = {'note': 'phoenix module present, probe API varies'}
    except Exception as e:
        out['phoenix_error'] = str(e)[:120]
    try:
        import aos_git_guard
        out['git_guard'] = aos_git_guard.inspect() if hasattr(aos_git_guard, 'inspect') else {}
    except Exception as e:
        out['git_error'] = str(e)[:80]
    # longrun.scorecard 可能较重，报告路径只标记存在性
    try:
        import aos_longrun
        out['longrun'] = {'module': 'aos_longrun', 'has_scorecard': hasattr(aos_longrun, 'scorecard')}
    except Exception as e:
        out['longrun_error'] = str(e)[:80]
    out['reserve_policy'] = {
        'never_exhaust_all': True,
        'notion_long_term': True,
        'local_db_realtime': True,
        'git_history': True,
    }
    out['ok'] = True
    return out


def protect() -> dict:
    """低水位保护：释放资源、暂停非紧急自主。"""
    s = snapshot()
    actions = []
    if s.get('low_water'):
        try:
            import resources
            actions.append({'release': resources.release()})
        except Exception as e:
            actions.append({'release_error': str(e)[:80]})
        try:
            from aos_liberty_freedom import set_level, get_level
            # 不擅自改用户设定的长期等级文件，仅临时建议降到 F2 执行面
            actions.append({'suggest_level': 'F2', 'current': get_level(),
                            'note': '低水位：建议暂缓探索/重任务，不自动永久降权'})
        except Exception:
            pass
    return {'ok': True, 'low_water': s.get('low_water'), 'actions': actions, 'snapshot': s, 'at': now()}


def summary_zh(snap: dict | None = None) -> str:
    s = snap or snapshot()
    return '\n'.join([
        '【肾】储备与恢复',
        f"· 低水位：{'是 — ' + str(s.get('low_water_reason')) if s.get('low_water') else '否'}",
        f"· 主机压力：{(s.get('pressure') or {}).get('level') or '未知'}",
        f"· 灾难恢复/快照：{'可读' if 'phoenix' in s else '暂不可读'}",
        '· 策略：不得耗尽全部资源；长期知识→Notion，实时→本地，工程→Git',
    ])
