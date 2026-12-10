#!/usr/bin/env python3
"""VELTRIX PARADOX · 平行世界 / 反事实 / 对抗 / 梦境 入口。"""
from __future__ import annotations

import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
RECEIPTS = ROOT / 'aos' / 'receipts' / 'paradox'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def bootstrap() -> dict:
    RECEIPTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    (ROOT / 'aos' / 'paradox').mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        from aos_nexus_features import upsert
        upsert('veltrix-aos', name='PARADOX Worlds', description='平行世界管理',
               module='aos_paradox_worlds.py', files=['aos_paradox_worlds.py'],
               status='implemented', requirement_source='PARADOX')
    except Exception:
        pass
    return {'ok': True, 'at': now()}


def handle_nl(text: str, *, source: str = 'local') -> dict:
    t = (text or '').strip()
    if not t:
        return {'ok': False, 'reply': None}

    if re.search(r'(创造.*三个.*世界|三个不同的发展世界|开三个实验世界)', t):
        from aos_paradox_worlds import create_n_worlds
        problem = re.sub(r'.*(世界|问题)[：:]\s*', '', t)
        if problem == t:
            problem = '非生产环境工程问题的多路线探索'
        r = create_n_worlds(problem, n=3)
        titles = []
        for w in r.get('worlds') or []:
            ww = w.get('world') or {}
            if ww.get('id'):
                titles.append(f"「{ww.get('title')}」")
        return {
            'ok': r.get('ok'), 'intent': 'paradox_worlds',
            'reply': (
                f"已创建 {r.get('n')} 个平行世界（{(r.get('budget') or {}).get('mode')} 调度）。\n"
                + ('、'.join(titles) if titles else '（创建失败，见错误）')
                + '\n均隔离于生产主线；预算受限，不会盲启完整虚机。'
            ),
            'result': r, 'at': now(),
        }

    if re.search(r'(完全不同的方法|不同方法解决)', t):
        from aos_paradox_worlds import create_n_worlds
        r = create_n_worlds(t[:200], n=3)
        return {'ok': r.get('ok'), 'intent': 'paradox_routes',
                'reply': f"已按三条不同技术路线开世界（n={r.get('n')}）。", 'result': r, 'at': now()}

    if re.search(r'(挑战|对抗).*(架构|方案)|codex.*挑战.*cursor|让\s*codex\s*挑战', t, re.I):
        from aos_paradox_adversary import start_debate
        r = start_debate(topic=t[:400], assignment={
            'creator': 'cursor', 'challenger': 'codex', 'verifier': 'deepseek'})
        return {'ok': r.get('ok'), 'intent': 'paradox_debate',
                'reply': (
                    f"已开启对抗：Cursor 创造 / Codex 挑战 / DeepSeek 验证。\n"
                    f"议题已写入总线；异议可并存，禁止为一致而掩盖问题。"
                ), 'result': r, 'at': now()}

    if re.search(r'(梦境|今天梦境|梦境模式.*发现)', t):
        from aos_paradox_dream import summary_zh, start, latest_findings
        if re.search(r'(开始|进入).*梦境', t):
            r = start(theme='自主研究：协作创新与架构改进')
            return {'ok': r.get('ok'), 'intent': 'paradox_dream',
                    'reply': f"梦境：{'已启动' if r.get('ok') else r.get('reason') or r.get('error')}",
                    'result': r, 'at': now()}
        return {'ok': True, 'intent': 'paradox_dream', 'reply': summary_zh(),
                'result': latest_findings(), 'at': now()}

    if re.search(r'(回到以前|历史版本|另一条路线|时间回溯)', t):
        from aos_paradox_history import list_decision_points, replay_from
        pts = list_decision_points(8)
        commits = pts.get('commits') or []
        if not commits:
            return {'ok': False, 'intent': 'paradox_history',
                    'reply': '暂无可用 Git 决策点。', 'at': now()}
        sha = commits[min(2, len(commits) - 1)]['sha']  # 稍早一点，非 HEAD
        r = replay_from(sha=sha, hypothesis=t[:300])
        return {'ok': r.get('ok'), 'intent': 'paradox_history',
                'reply': (
                    f"已从历史 {sha[:8]} 开隔离回溯世界"
                    f"{' '+r.get('world_id') if r.get('world_id') else ''}。\n"
                    f"不会覆盖生产。说明：{r.get('note')}"
                ), 'result': r, 'at': now()}

    if re.search(r'(融合|最好的成果).*(世界|起来)|把三个世界', t):
        from aos_paradox_worlds import list_worlds
        from aos_paradox_merge import propose_fusion
        ids = [w['id'] for w in (list_worlds(status='all').get('worlds') or []) if w.get('status') != 'closed'][:3]
        if len(ids) < 2:
            return {'ok': False, 'intent': 'paradox_merge',
                    'reply': '可用世界不足 2 个，请先创造实验世界。', 'at': now()}
        r = propose_fusion(ids, goal=t[:300])
        return {'ok': r.get('ok'), 'intent': 'paradox_merge',
                'reply': '已生成融合方案（不自动写生产；需独立验收与审批）。', 'result': r, 'at': now()}

    if re.search(r'(回流现实|回归现实|成果回归|实验.*合入|安全回流)', t):
        from aos_paradox_worlds import list_worlds
        from aos_paradox_merge import request_reality_return
        worlds = [w for w in (list_worlds(status='all').get('worlds') or [])
                  if w.get('status') not in ('closed',)]
        if not worlds:
            return {'ok': False, 'intent': 'paradox_return',
                    'reply': '没有可回流的实验世界。请先创建并跑出结果。', 'at': now()}
        wid = worlds[0].get('id')
        r = request_reality_return(
            world_id=wid,
            artifact_summary=t[:400] or f'return {wid}',
        )
        if not r.get('ok'):
            return {'ok': False, 'intent': 'paradox_return',
                    'reply': f"回流被拒绝：{r.get('error')}。{r.get('note') or ''}",
                    'result': r, 'at': now()}
        rr = r.get('reality_return') or {}
        return {
            'ok': True, 'intent': 'paradox_return',
            'reply': (
                f"已登记安全回流计划（世界 {wid}）。\n"
                f"阶段：{r.get('phase')} · 生产写入：否 · 自动合入：否\n"
                f"审批票：{rr.get('ticket_id') or '未出票/需补全'}\n"
                f"实验环境不会获得生产控制权；批准前不会改主线。"
            ),
            'result': r, 'at': now(),
        }

    if re.search(r'(关闭所有实验世界|关掉所有世界|关闭全部平行)', t):
        from aos_paradox_worlds import close_all
        r = close_all(reason=f'nl:{source}')
        return {'ok': True, 'intent': 'paradox_close',
                'reply': f"已关闭 {r.get('n')} 个实验世界。", 'result': r, 'at': now()}

    if re.search(r'(反事实|如果当初|另一种架构)', t):
        from aos_paradox_counterfactual import propose, run_minimal_probe
        r = propose(t[:400])
        probe = None
        if r.get('world'):
            probe = run_minimal_probe(r['world'])
        return {'ok': r.get('ok'), 'intent': 'paradox_cf',
                'reply': (
                    f"已登记反事实假设到隔离世界 {r.get('world') or ''}。\n"
                    f"探针：{'通过' if (probe or {}).get('ok') else '未通过/未跑'}。"
                    f"纯文字不作为实验结论。"
                ), 'result': {'propose': r, 'probe': probe}, 'at': now()}

    if re.search(r'(质疑自身|过度设计|有没有多余模块)', t):
        from aos_paradox_question import audit_assumptions
        r = audit_assumptions()
        n = len((r.get('audit') or {}).get('findings') or [])
        return {'ok': True, 'intent': 'paradox_question',
                'reply': f'自主质疑完成，{n} 条发现（仅建议，不改安全策略）。', 'result': r, 'at': now()}

    if re.search(r'(平行世界|paradox|实验世界状态)', t, re.I):
        from aos_paradox_report import render
        rep = render()
        return {'ok': True, 'intent': 'paradox', 'reply': rep.get('reply'), 'result': rep, 'at': now()}

    return {'ok': False, 'reply': None}


if __name__ == '__main__':
    cmd = (sys.argv[1] if len(sys.argv) > 1 else 'help').strip()
    if cmd == 'bootstrap':
        print(json.dumps(bootstrap(), ensure_ascii=False, indent=2))
    elif cmd == 'nl' and len(sys.argv) > 2:
        print(json.dumps(handle_nl(' '.join(sys.argv[2:])), ensure_ascii=False, indent=2, default=str))
    elif cmd == 'report':
        from aos_paradox_report import render
        print(render().get('reply'))
    else:
        print(json.dumps({'usage': 'bootstrap|report|nl <text>'}, indent=2))
