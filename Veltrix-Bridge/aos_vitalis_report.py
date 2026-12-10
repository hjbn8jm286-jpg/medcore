#!/usr/bin/env python3
"""VITALIS V13 · Telegram 中文生命状态报告（真实记录，接 LIBERTY）。"""
from __future__ import annotations

from datetime import datetime, timezone


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def render(*, depth: str = 'normal') -> dict:
    sections = []
    try:
        from aos_vitalis_guard import summary_zh as g, sense
        s = sense(quick=True)
        m = s.get('matrix') or {}
        sections.append(
            f"【经络】互联 {m.get('pass_complete')}/{m.get('paths_total')}，"
            f"失败 {m.get('fail') or 0}"
        )
        sections.append(g())
    except Exception as e:
        sections.append(f'【经络/卫】暂不可读：{e}')
    try:
        from aos_vitalis_qi import summary_zh as q
        sections.append(q())
    except Exception as e:
        sections.append(f'【气】{e}')
    try:
        from aos_vitalis_blood import summary_zh as b
        sections.append(b())
    except Exception as e:
        sections.append(f'【血】{e}')
    try:
        from aos_vitalis_heart import summary_zh as h
        sections.append(h())
    except Exception as e:
        sections.append(f'【循环】{e}')
    try:
        from aos_vitalis_kidney import summary_zh as k
        sections.append(k())
    except Exception as e:
        sections.append(f'【储备】{e}')
    try:
        from aos_vitalis_liver import summary_zh as lv
        sections.append(lv())
    except Exception as e:
        sections.append(f'【阻塞】{e}')
    try:
        from aos_vitalis_spirit import summary_zh as sp
        sections.append(sp())
    except Exception as e:
        sections.append(f'【战略】{e}')
    try:
        from aos_vitalis_yinyang import summary_zh as yy
        sections.append(yy())
    except Exception as e:
        sections.append(f'【阴阳】{e}')
    try:
        from aos_vitalis_vitals import summary_zh as vt
        sections.append(vt())
    except Exception as e:
        sections.append(f'【指标】{e}')

    # 创造：最近回执
    try:
        from pathlib import Path
        root = Path.home() / 'Veltrix-Workspace' / 'aos' / 'receipts' / 'vitalis'
        files = sorted(root.glob('create-*.json')) if root.is_dir() else []
        if files:
            sections.append(f'【创造】最近创造闭环回执：{files[-1].name}')
        else:
            sections.append('【创造】尚无 VITALIS 创造闭环回执（如实）')
    except Exception:
        pass

    if depth == 'minimal':
        # 一句话
        text = sections[0] if sections else 'VITALIS 状态暂不可用'
        # 拼气压力
        one = '；'.join(s.split('\n')[0] for s in sections[:4])
        text = one[:500]
    elif depth == 'strategy':
        text = '【VITALIS 战略生命报告】\n\n' + '\n\n'.join(sections)
    else:
        text = '【VITALIS 生命状态】\n\n' + '\n\n'.join(sections)

    return {'ok': True, 'depth': depth, 'reply': text, 'at': now(), 'sections_n': len(sections)}


def answer_nl(text: str) -> dict | None:
    """识别 VITALIS 口语问句；非此类返回 None。"""
    import re
    t = (text or '').strip()
    if not t:
        return None
    if re.search(r'(整个系统状态|生命状态|经络|气血|vitalis|系统怎么样了)', t, re.I):
        return render(depth='normal')
    if re.search(r'(今天.*创造了什么|创造了什么|成果)', t):
        r = render(depth='minimal')
        # 侧重创造段
        full = render(depth='normal')
        create = [s for s in (full.get('reply') or '').split('\n\n') if '创造' in s or '战略' in s]
        return {'ok': True, 'reply': '\n\n'.join(create) or r.get('reply'), 'intent': 'vitalis_create'}
    if re.search(r'(堵住了|阻塞|卡住|疏导)', t):
        from aos_vitalis_liver import drain, summary_zh
        d = drain(dry_run=False)
        return {'ok': True, 'reply': summary_zh() + '\n\n疏导动作：' + str(d.get('actions'))[:800],
                'result': d, 'intent': 'vitalis_block'}
    if re.search(r'(自己商量|下一步做什么|商量下一步)', t):
        from aos_vitalis_spirit import top_suggestions
        sug = top_suggestions(5)
        col = {'ok': False, 'deferred': True}
        try:
            from aos_liberty_freedom import allow
            if allow('collab').get('ok'):
                from aos_liberty_autonomy import request_collab
                col = request_collab(topic='VITALIS：请基于真实状态商量下一步最值得做的事', initiator='vitalis-nl')
        except Exception as e:
            col = {'ok': False, 'error': str(e)[:120]}
        lines = ['基于真实候选，请三 AI 商量下一步：', '', '当前候选：']
        for i, s in enumerate(sug.get('suggestions') or [], 1):
            lines.append(f"{i}. {s.get('title')}")
        if not sug.get('suggestions'):
            lines.append('（暂无高置信候选）')
        if col.get('ok'):
            lines.append('\n协作消息：已写入总线（真实，非模拟）。')
        else:
            lines.append(f"\n协作：{col.get('error') or col.get('deferred') or '未发送'}")
        return {'ok': True, 'reply': '\n'.join(lines), 'intent': 'vitalis_plan', 'collab': col}
    return None
