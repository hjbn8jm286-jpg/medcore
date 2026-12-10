#!/usr/bin/env python3
"""VELTRIX CORTEX 门面 · 仿脑组织与全域潜能。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def bootstrap() -> dict:
    from aos_cortex_registry import scan_host
    from aos_cortex_cells import seed_standard_workflows
    from aos_cortex_skills import seed_skills
    from aos_cortex_potential import scorecard
    from aos_nexus_features import upsert

    scan = scan_host()
    flows = seed_standard_workflows()
    skills = seed_skills()
    card = scorecard()
    for name, desc, mod in [
        ('CORTEX Capability Registry', '全域能力发现与登记', 'aos_cortex_registry.py'),
        ('CORTEX Cells & Workflows', '能力单元与已验证组合', 'aos_cortex_cells.py'),
        ('CORTEX Cognition', 'L1-L6 认知与注意力', 'aos_cortex_cognition.py'),
        ('CORTEX Skills', '数字技能生成复用', 'aos_cortex_skills.py'),
        ('CORTEX Forge', '受控工具创造', 'aos_cortex_forge.py'),
    ]:
        upsert('veltrix-aos', name=name, description=desc, module=mod,
               files=[mod], status='implemented', requirement_source='CORTEX')
    return {'ok': True, 'scan': {'registered': scan.get('registered'), 'underused': scan.get('underused')},
            'flows': flows, 'skills': skills, 'potential': card.get('card', {}).get('counts')}


def handle_nl(text: str, *, source: str = 'local') -> dict:
    t = (text or '').strip()
    out = {'ok': True, 'source': source, 'at': now(), 'text': t, 'intent': 'cortex'}

    if re.search(r'哪些现有能力没有充分|未充分利用|能力发现|还有哪些.*能力', t):
        from aos_cortex_registry import scan_host, list_capabilities
        scan_host()
        u = list_capabilities(underused_only=True)
        lines = ['尚未充分利用的能力：']
        for i in u.get('items', [])[:15]:
            lines.append(f"· {i.get('name')} — {i.get('how')} [{i.get('status')}]")
        if len(lines) == 1:
            lines.append('（当前无 underused 标记；可用 / 说「潜力评估」查看计数）')
        from aos_cortex_potential import scorecard
        c = scorecard()['card']['counts']
        lines.append('')
        lines.append(f"已发现 {c['discovered_capabilities']} · 已验证 {c['verified_capabilities']} · "
                     f"生产工作流 {c['composable_workflows_production']} · 技能 {c['skills_production']}")
        out['reply'] = '\n'.join(lines)
        return out

    if re.search(r'最值得推进|检查我的全部项目|注意力|该做什么', t):
        from aos_cortex_cognition import attention_tick
        a = attention_tick()
        focus = (a.get('attention') or {}).get('focus')
        if not focus:
            out['reply'] = '当前没有高价值待办（不会为了忙碌而造任务）。'
        else:
            out['reply'] = (
                f"建议聚焦：[{focus.get('kind')}] {focus.get('title')}\n"
                f"价值分：{focus.get('value')}（非百分比）\n"
                f"下一步：{(focus.get('ready') or [{}])[0].get('title')}"
            )
        out['attention'] = a.get('attention')
        return out

    if re.search(r'变成自动化技能|提炼.*技能|生成技能', t):
        from aos_cortex_skills import seed_skills, find_skill
        s = seed_skills()
        out['reply'] = f"已提炼/验证技能：{json.dumps(s.get('minted'), ensure_ascii=False)}"
        return out

    if re.search(r'潜力评估|能力评估|scorecard', t):
        from aos_cortex_potential import scorecard
        c = scorecard()['card']
        lines = ['CORTEX 潜力计数（无虚构%）：']
        for k, v in (c.get('counts') or {}).items():
            lines.append(f'· {k}: {v}')
        if c.get('gaps'):
            lines.append('缺口：')
            for g in c['gaps'][:8]:
                lines.append(f"· {g.get('gap')}")
        out['reply'] = '\n'.join(lines)
        return out

    if re.search(r'创造工具|新的辅助工具|锻造工具', t):
        from aos_cortex_forge import forge_tool
        r = forge_tool('dep-list', t)
        if not r.get('ok'):
            out['reply'] = f"工具创造未执行：{r.get('error') or r.get('note')}"
        else:
            out['reply'] = f"已锻造只读工具 {r['tool']['id']} @ {r['tool']['path']}（测试通过）"
        return out

    # default → cognition router
    from aos_cortex_cognition import route
    r = route(t, source=source)
    out['reply'] = r.get('reply') or json.dumps(r.get('selection'), ensure_ascii=False)
    out['cognition'] = r.get('selection')
    out['level'] = (r.get('selection') or {}).get('level')
    return out


if __name__ == '__main__':
    import sys
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'bootstrap'
    if cmd == 'bootstrap':
        print(json.dumps(bootstrap(), ensure_ascii=False, indent=2))
    else:
        print(json.dumps(handle_nl(' '.join(sys.argv[1:])), ensure_ascii=False, indent=2))
