#!/usr/bin/env python3
"""夜莺 · VELTRIX Nexus 门面：NL 意图、工作台、能力发现、编排入口。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
WB = ROOT / 'aos' / 'nexus' / 'workbench.json'
RECEIPTS = ROOT / 'aos' / 'receipts' / 'nexus'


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


# ── N1 自然语言意图 ──────────────────────────────────────────

INTENT_RULES = [
    ('help', re.compile(r'(能帮我做什么|你会什么|使用帮助|能力|怎么用|你现在能)', re.I)),
    ('sentinel', re.compile(
        r'(主动巡检|自主任务|候选任务|暂停全部自主|恢复自主|SENTINEL|哨兵|'
        r'晨报|晚报|周报|切换.*(待命|观察|建议|维护|研发|全域)|发现了什么)', re.I)),
    ('cortex', re.compile(
        r'(没有充分|未充分利用|最值得推进|检查我的全部项目|变成自动化技能|'
        r'潜力评估|能力发现|锻造工具|创造工具|CORTEX|仿脑|注意力调度)', re.I)),
    ('titan', re.compile(
        r'(给我开发一个|从零开发|完整.*(平台|软件|应用)|重新设计|底层架构|迁移到|'
        r'三个 AI 联合|联合解决|继续推进这个项目|距离正式发布|哪些功能没有完成|'
        r'让\s*Codex\s*接手最难|TITAN|黑豹|复杂工程|大型重构)', re.I)),
    ('matrix', re.compile(
        r'(110\s*条|110条|互联路径|MATRIX\s*状态|matrix\s*状态|矩阵状态|'
        r'MATRIX\s*报告|路径回归|互联基线)', re.I)),
    ('budget', re.compile(
        r'(还有多少预算|查看预算|预算.*(多少|情况|用完)|哪个.*额度|'
        r'为什么不执行|阻塞原因|等待队列|被阻塞的任务|'
        r'暂停其他任务.*优先|优先执行我的)', re.I)),
    ('continue', re.compile(
        r'(继续昨天|继续上次|接着做|继续工作|赶快.*继续|给我继续|^继续$|^接着$)', re.I)),
    ('progress', re.compile(r'(怎么样了|进度|开发得|完成了什么|项目状态|status)', re.I)),
    ('handoff', re.compile(r'(接手|接管|转交|交接).*(cursor|codex|deepseek)|(让\s*(cursor|codex|deepseek).*(接手|接管))', re.I)),
    ('ai_status', re.compile(r'(ai\s*状态|谁在工作|哪个ai|智能体状态)', re.I)),
    ('nodes', re.compile(r'(节点|八个节点|vm|虚机)', re.I)),
    ('health', re.compile(r'(检查.*(电脑|系统|资源)|哪些.*关掉|健康|压力|pageout)', re.I)),
    ('pause', re.compile(r'(暂停全部|全部暂停|紧急停止|stop\s*all)', re.I)),
    ('approve', re.compile(
        r'(批准|审批|同意|拒绝|暂缓|待审批|待批准|查看详情).{0,12}(操作|任务|风险|票|AP-|ST-)?|'
        r'^(批准|拒绝|暂缓|同意|通过|有哪些待审批|待审批)$', re.I)),
    ('features', re.compile(r'(功能资产|已有功能|防重复|feature)', re.I)),
    ('memory', re.compile(r'(共享记忆|用户上下文|我的偏好|长期目标)', re.I)),
    ('new_task', re.compile(r'(新建任务|帮我做|实现|开发|修复|写一个)', re.I)),
    ('projects', re.compile(r'(全部项目|有哪些项目|项目列表)', re.I)),
    ('results', re.compile(
        r'(最新成果|成果目录|产物|receipt)|(?<!回流)(?<!回归)(?<!同步)成果(?!回流|回归)',
        re.I)),
]


def classify_intent(text: str) -> dict:
    t = (text or '').strip()
    if not t:
        return {'intent': 'empty', 'confidence': 0}
    if t.startswith('/'):
        return {'intent': 'slash_command', 'confidence': 1.0, 'raw': t}
    for name, rx in INTENT_RULES:
        if rx.search(t):
            return {'intent': name, 'confidence': 0.85, 'raw': t}
    return {'intent': 'goal', 'confidence': 0.6, 'raw': t}


def _detect_agents(text: str) -> dict:
    t = text.lower()
    from_a = to_a = None
    # 让 X 接手 Y / X 转交 Y
    m = re.search(r'让\s*(codex|cursor|deepseek).*(接手|接管|继续).*(cursor|codex|deepseek)?', t, re.I)
    if m:
        to_a = m.group(1).lower()
    m2 = re.search(r'(cursor|codex|deepseek).*(转交|交给|handoff).*(cursor|codex|deepseek)', t, re.I)
    if m2:
        from_a, to_a = m2.group(1).lower(), m2.group(3).lower()
    if not from_a:
        for a in ('cursor', 'codex', 'deepseek'):
            if a in t and a != to_a:
                from_a = a
                break
    return {'from': from_a, 'to': to_a}


def handle_nl(text: str, *, source: str = 'local', chat_id: str | int | None = None) -> dict:
    """统一 NL 入口：LIBERTY 语义理解 → 能力匹配 → 执行/选项。"""
    # GENESIS：能力账本 / 生产力指标（查询类，不进 Goal）
    try:
        from aos_genesis import handle_nl as genesis_nl
        gr = genesis_nl(text)
        if gr:
            return {'ok': True, 'source': source, 'at': now(), 'text': text, **gr}
    except Exception:
        pass

    # 跨节点只读探测（白名单；不进 Goal）
    try:
        from aos_node_probe import handle_nl as node_probe_nl
        nr = node_probe_nl(text)
        if nr:
            return {'ok': nr.get('ok', True), 'source': source, 'at': now(), 'text': text, **nr}
    except Exception:
        pass

    # 跨节点白名单实操（uname/df/…；审计；不进 Goal）
    try:
        from aos_node_actions import handle_nl as node_act_nl
        na = node_act_nl(text)
        if na:
            return {'ok': na.get('ok', True), 'source': source, 'at': now(), 'text': text, **na}
    except Exception:
        pass

    # 浏览器：真实打开 URL（非 scrape）
    try:
        from aos_omniverse_web import handle_nl as web_nl
        wr = web_nl(text)
        if wr:
            return {'ok': wr.get('ok', True), 'source': source, 'at': now(), 'text': text, **wr}
    except Exception:
        pass

    # 记忆 / 预算统一只读门面
    try:
        from aos_memory_facade import handle_nl as mem_nl
        mr = mem_nl(text)
        if mr:
            return {'ok': True, 'source': source, 'at': now(), 'text': text, **mr}
    except Exception:
        pass
    try:
        from aos_budget_facade import handle_nl as bfac_nl
        bfr = bfac_nl(text)
        if bfr:
            return {'ok': True, 'source': source, 'at': now(), 'text': text, **bfr}
    except Exception:
        pass

    # 72h/7d 稳定性观察（禁止提前 PASS）
    try:
        from aos_stability_watch import handle_nl as stab_nl
        sr = stab_nl(text)
        if sr:
            return {'ok': True, 'source': source, 'at': now(), 'text': text, **sr}
    except Exception:
        pass

    # 跨设备成果回传
    try:
        from aos_omniverse_deliver import handle_nl as deliver_nl
        cid = int(chat_id) if chat_id is not None else None
        dr = deliver_nl(text, chat_id=cid)
        if dr:
            return {'ok': dr.get('ok', True), 'source': source, 'at': now(), 'text': text, **dr}
    except Exception:
        pass

    # PARADOX 安全回流（须先于 results「成果」泛匹配）
    if re.search(r'(回流现实|回归现实|成果回归|实验.*合入|安全回流|实验成果回流)', text or ''):
        try:
            import aos_paradox
            pr = aos_paradox.handle_nl(text, source=source)
            if pr.get('reply'):
                return {'ok': pr.get('ok', True), 'source': source, 'at': now(),
                        'text': text, **pr, 'intent': pr.get('intent') or 'paradox_return'}
        except Exception as e:
            return {'ok': False, 'intent': 'paradox_return', 'source': source, 'at': now(),
                    'text': text, 'reply': f'回流处理失败：{e}'}

    # 预算/阻塞查询必须先于审批/SENTINEL，避免「为什么不执行」被误吃
    if re.search(
            r'(还有多少预算|查看预算|预算.*(多少|情况|用完)|哪个.*额度|'
            r'为什么不执行|阻塞原因|等待队列|被阻塞的任务|'
            r'暂停其他任务.*优先|优先执行我的)', text or ''):
        try:
            from aos_budget_director import handle_nl as budget_nl
            br = budget_nl(text)
            if br:
                return {'ok': True, 'intent': 'budget', 'source': source, 'at': now(),
                        'text': text, **br}
        except Exception as e:
            return {'ok': False, 'intent': 'budget', 'source': source, 'at': now(),
                    'text': text, 'reply': f'预算查询暂不可用：{e}'}

    # 审批自由语言优先（批准/拒绝/暂缓/详情/待办），再 SENTINEL 短回复
    try:
        import aos_approval
        nl = aos_approval.handle_nl(text, actor=f'nexus:{source}', channel='prod')
        if nl is not None:
            return {'ok': nl.get('ok', True), 'intent': 'approval_nl', 'source': source,
                    'at': now(), 'text': text, 'reply': nl.get('reply') or nl.get('text'),
                    'ticket_id': nl.get('ticket_id'), 'decision': nl.get('decision'),
                    'error': nl.get('error')}
    except Exception:
        pass
    try:
        from aos_sentinel_decide import handle_reply
        d = handle_reply(text)
        if d is not None:
            return {'ok': d.get('ok', True), 'intent': 'sentinel_decide', 'source': source,
                    'at': now(), 'text': text, 'reply': d.get('reply'), 'error': d.get('error')}
    except Exception:
        pass

    # LIBERTY：开放语义中枢（正则仅快路径）；带对话上下文
    liberty_cls = None
    voice_flag = str(source or '').endswith('voice') or 'voice' in str(source or '')
    try:
        from aos_liberty_nl import classify as liberty_classify
        liberty_cls = liberty_classify(text, chat_id=chat_id, prefer_ai=True, voice=voice_flag)
    except Exception:
        liberty_cls = None
    if liberty_cls and liberty_cls.get('intent') and liberty_cls.get('intent') != 'slash':
        intent = liberty_cls['intent']
        cls = {'intent': intent, 'confidence': liberty_cls.get('confidence'), 'raw': text,
               'via': liberty_cls.get('via'), 'slots': liberty_cls.get('slots') or {},
               'speech_act': liberty_cls.get('speech_act'),
               'semantic': liberty_cls.get('semantic'),
               'project_hint': liberty_cls.get('project_hint')}
    else:
        cls = classify_intent(text)
        intent = cls['intent']
    # GENESIS P0：硬闸 — 寒暄/闲聊不得被 AI 打成 goal/novel
    if re.search(
            r'^(你好|谢谢|早上好|晚安|在吗|哈哈|嗨|嘿|随便聊聊|聊聊天|没事|'
            r'随便说说|搭个话|你会聊天吗|今天怎么样|辛苦了|嗯|哦|好的|行|ok|收到)[。.!！]?$',
            (text or '').strip(), re.I):
        intent = 'chat'
        if isinstance(cls, dict):
            cls['intent'] = 'chat'
            cls['speech_act'] = 'chat'
    out = {'ok': True, 'intent': intent, 'source': source, 'at': now(), 'text': text,
           'nl': liberty_cls or cls,
           'speech_act': (liberty_cls or {}).get('speech_act') or cls.get('speech_act')}

    if intent == 'empty':
        return {**out, 'ok': False, 'reply': '请告诉我你想做什么。'}

    # 预算可视化控制台（查询类永不因席位满而拒绝）
    if intent == 'budget' or re.search(
            r'(还有多少预算|查看预算|为什么不执行|等待队列|被阻塞的任务|哪个.*额度|'
            r'暂停其他任务.*优先|优先执行我的)', text or ''):
        try:
            from aos_budget_director import handle_nl as budget_nl
            br = budget_nl(text)
            if br:
                return {**out, **br, 'intent': 'budget', 'ok': True}
        except Exception as e:
            out['reply'] = f'预算查询暂不可用：{e}'
            out['intent'] = 'budget'
            return out

    if intent == 'slash_command':
        try:
            from aos_telegram import parse_command
            from aos_remote import handle_command
            action, body = parse_command(text)
            if action == 'nexus':
                return handle_nl(body.get('text') or text, source=source)
            return {**out, 'routed': 'slash', 'result': handle_command(action, body),
                    'reply': f'已执行 /{action}'}
        except Exception as e:
            return {**out, 'ok': False, 'error': str(e)[:200]}

    if intent == 'help':
        from aos_nexus_notify import capability_catalog
        cat = capability_catalog()
        lines = ['我现在能帮你做这些事：', '']
        for c in cat.get('capabilities', [])[:12]:
            lines.append(f"· {c['name']}（{c['status']}）")
            lines.append(f"  例：{c.get('example')}")
        lines.append('')
        lines.append('也可以直接说目标，例如：「继续昨天的工作」「MedCore 进度怎么样」')
        lines.append('复杂工程（TITAN）：「给我开发一个新的软件」「重新设计底层架构」')
        out['reply'] = '\n'.join(lines)
        out['catalog'] = cat
        return out

    if intent == 'sentinel':
        # 汇报时刻表自然语言调整（优先于晨晚报触发）
        try:
            from aos_liberty_schedule import parse_nl as sched_nl, summary_zh as sched_zh
            if re.search(r'(改成|改为|调整|几点|报告频率)', text or ''):
                sr = sched_nl(text)
                if sr and sr.get('ok'):
                    out['reply'] = '已更新汇报时刻：' + '；'.join(sr.get('changed') or []) + '\n\n' + sched_zh()
                    out['result'] = sr
                    return out
            if re.search(r'(报告频率|汇报时刻|汇报时间表)', text or ''):
                out['reply'] = sched_zh()
                return out
        except Exception:
            pass
        try:
            from aos_sentinel import handle_nl as sentinel_nl
            r = sentinel_nl(text, source=source)
            return {**out, **r, 'intent': 'sentinel'}
        except Exception as e:
            out['reply'] = f'SENTINEL 处理失败：{e}'
            return out

    if intent == 'cortex':
        try:
            from aos_cortex import handle_nl as cortex_nl
            r = cortex_nl(text, source=source)
            return {**out, **r, 'intent': 'cortex'}
        except Exception as e:
            out['reply'] = f'CORTEX 处理失败：{e}'
            return out

    if intent == 'titan':
        try:
            from aos_titan import handle_complex
            r = handle_complex(text, source=source)
            if r.get('fallback') == 'nexus_simple':
                pass  # fall through
            else:
                return {**out, **r, 'intent': 'titan'}
        except Exception as e:
            out['reply'] = f'TITAN 处理失败：{e}'
            return out

    if intent == 'vitalis':
        try:
            import aos_vitalis
            r = aos_vitalis.handle_nl(text, source=source)
            if r.get('reply'):
                return {**out, **r, 'intent': 'vitalis'}
            # 默认生命状态报告
            rep = aos_vitalis.report(depth='normal')
            return {**out, 'reply': rep.get('reply'), 'result': rep, 'intent': 'vitalis'}
        except Exception as e:
            out['reply'] = f'VITALIS 处理失败：{e}'
            return out

    if intent == 'paradox':
        try:
            import aos_paradox
            r = aos_paradox.handle_nl(text, source=source)
            if r.get('reply'):
                return {**out, **r, 'intent': 'paradox'}
            from aos_paradox_report import render
            rep = render()
            return {**out, 'reply': rep.get('reply'), 'result': rep, 'intent': 'paradox'}
        except Exception as e:
            out['reply'] = f'PARADOX 处理失败：{e}'
            return out

    if intent == 'omniverse':
        try:
            import aos_omniverse
            r = aos_omniverse.handle_nl(text, source=source)
            if r.get('reply'):
                return {**out, **r, 'intent': 'omniverse'}
            rep = aos_omniverse.report()
            return {**out, 'reply': rep.get('reply'), 'result': rep, 'intent': 'omniverse'}
        except Exception as e:
            out['reply'] = f'OMNIVERSE 处理失败：{e}'
            return out

    if intent == 'clarify':
        out['reply'] = (liberty_cls or {}).get('clarify') or (
            '我需要再明确一点：你是想查进度、交接任务、审批，还是下达新目标？'
        )
        out['ok'] = True
        try:
            from aos_liberty_semantic import write_trace
            write_trace(raw=text, voice_stt=None, understanding=liberty_cls or {},
                        route=out, block='clarify', error_code='needs_clarify',
                        solution=out['reply'])
        except Exception:
            pass
        return out

    if intent == 'chat':
        # GENESIS P0：闲聊保持对话，绝不转工程任务
        soft = (text or '').strip()
        if re.search(r'(谢谢|辛苦)', soft):
            out['reply'] = '不客气。有具体目标、进度查询或设备操作时直接说就行。'
        elif re.search(r'(随便聊聊|聊聊天|搭个话)', soft):
            out['reply'] = (
                '可以。我更擅长帮你推进工程与设备操作——'
                '比如「进度怎么样」「继续 OMNIVERSE」「无线连接 iPad」，'
                '或直接说一个想完成的事。不必学命令。'
            )
        else:
            out['reply'] = (
                '在的。我是 VELTRIX 对话入口——可以直接说目标、问进度、让我操作电脑/应用，'
                '或问「我能做什么」。不必学习固定指令。'
            )
        out['ok'] = True
        out['failure_class'] = None
        return out

    if intent == 'knowledge':
        # 知识咨询：不走 Goal 引擎；给能力/概念说明
        try:
            from aos_liberty_semantic import discover_capabilities
            caps = discover_capabilities(text)
            lines = ['关于你的问题，我先对照现有能力与模块说明：', '']
            for c in (caps.get('matched') or caps.get('capabilities') or [])[:6]:
                lines.append(f"· {c.get('name')}（{c.get('status')}）")
                if c.get('example'):
                    lines.append(f"  例：{c.get('example')}")
            if not (caps.get('matched') or []):
                lines.append('能力注册表里没有直接条目；你可以把它当成工程目标下达，我会尝试组合工具。')
            lines.append('')
            lines.append('若要我实际执行，请直接说具体动作（例如「打开应用 Safari」或「查 MedCore 进度」）。')
            out['reply'] = '\n'.join(lines)
            out['result'] = caps
        except Exception as e:
            out['reply'] = f'知识查询暂不可用：{e}。仍可直接下达目标。'
        return out

    if intent == 'novel':
        # 显式未知任务通道（也常经 goal 附带 open_ended）
        intent = 'goal'

    if intent == 'menu':
        try:
            from aos_liberty_menu import main_menu
            out['reply'] = '请选择：'
            out['markup'] = main_menu()
        except Exception as e:
            out['reply'] = f'菜单暂不可用：{e}'
        return out

    if intent == 'report_depth':
        try:
            from aos_liberty_report import render
            from aos_liberty_dialog import load
            depth = (liberty_cls or {}).get('depth') or (load(chat_id).get('report_depth') if chat_id is not None else None) or 'normal'
            r = render(depth)
            out['reply'] = r.get('reply')
            out['result'] = r
        except Exception as e:
            out['reply'] = f'报告生成失败：{e}'
        return out

    if intent == 'freedom':
        try:
            from aos_liberty_freedom import parse_level_nl, set_level, summary_zh, pause_all
            from aos_liberty_menu import freedom_menu
            want = parse_level_nl(text)
            if want == 'pause':
                out['reply'] = pause_all(by=f'nexus:{source}').get('reply')
            elif want and want.startswith('F'):
                r = set_level(want, by=f'nexus:{source}')
                out['reply'] = summary_zh() if r.get('ok') else (r.get('error') or '切换失败')
            else:
                out['reply'] = summary_zh() + '\n\n可点按钮切换，或说「切换到 F3」。'
                out['markup'] = freedom_menu()
        except Exception as e:
            out['reply'] = f'自由度查询失败：{e}'
        return out

    if intent == 'resume_auto':
        try:
            from aos_liberty_freedom import resume
            out['reply'] = resume(by=f'nexus:{source}').get('reply')
        except Exception as e:
            out['reply'] = f'恢复失败：{e}'
        return out

    if intent == 'suggestions':
        try:
            from aos_liberty_report import render
            from aos_liberty_freedom import caps
            r = render('normal')
            c = caps()
            extra = []
            if c.get('auto_explore'):
                extra.append('· 可在探索预算内做隔离技术实验（说「开展隔离实验」）。')
            if c.get('auto_org'):
                extra.append('· 可让三 AI 临时组队攻坚（说「你们三个商量一下」）。')
            out['reply'] = (r.get('reply') or '') + ('\n\n额外建议：\n' + '\n'.join(extra) if extra else '')
        except Exception as e:
            out['reply'] = f'建议生成失败：{e}'
        return out

    if intent == 'collab':
        try:
            from aos_liberty_autonomy import request_collab
            r = request_collab(topic=(text or '')[:500], initiator=f'nexus:{source}')
            if not r.get('ok'):
                err = r.get('error')
                if err == 'freedom_denied':
                    out['reply'] = f'当前自由度 {r.get("level")} 不允许跨 AI 自主协作。可说「切换到 F4」或「F5」。'
                elif err == 'duplicate_blocked':
                    out['reply'] = f'防重复门禁拦截：{(r.get("preflight") or {}).get("reason") or "疑似重复"}'
                else:
                    out['reply'] = f'协作发起失败：{err}'
                return out
            out['reply'] = (
                '已请 Cursor / Codex / DeepSeek 在总线上交换意见（真实消息，非模拟）。\n'
                '出发前已检查共享状态与功能资产，避免重复派发。\n'
                '有高风险步骤仍会单独请你审批。'
            )
            out['result'] = r
        except Exception as e:
            out['reply'] = f'协作发起失败：{e}'
        return out

    if intent == 'explore':
        try:
            from aos_liberty_autonomy import start_explore
            topic = (text or '').strip()
            # 仅「开展隔离实验」类短句 → 请补充；带具体方向则直接登记
            if re.search(r'^(开展隔离实验|探索|主动研究)[。.!！]?$', topic):
                out['reply'] = (
                    '探索任务将在隔离环境与探索预算内登记（不消耗全部额度、不擅自开高成本新项目）。\n'
                    '请补充想探索的方向，例如「优化工作流 / 新技术调研 / 性能优化」。'
                )
                out['needs_followup'] = True
                return out
            r = start_explore(topic=topic, by=f'nexus:{source}')
            if not r.get('ok'):
                err = r.get('error')
                if err == 'freedom_denied':
                    out['reply'] = f'当前自由度 {r.get("level")} 不允许自主探索。可切换到 F4/F5。'
                elif err == 'duplicate_blocked':
                    out['reply'] = f'防重复：{(r.get("preflight") or {}).get("reason") or "已有类似能力"}'
                else:
                    out['reply'] = f'探索登记失败：{err}'
                return out
            out['reply'] = (
                f"已登记隔离探索 {r.get('explore_id')}（预算受控，非正式立项）。\n"
                f"主题：{topic[:120]}"
            )
            out['result'] = r
        except Exception as e:
            out['reply'] = f'探索入口失败：{e}'
        return out

    if intent == 'notify_on_done':
        out['reply'] = (
            '好的。当前焦点任务完成后我会通知你'
            '（若尚无焦点任务，请先说明要跟踪哪一项，或说「进度」查看进行中任务）。'
        )
        out['notify_on_done'] = True
        return out

    if intent == 'progress':
        # 默认中文可读报告
        try:
            from aos_liberty_report import render
            from aos_liberty_dialog import load
            depth = 'normal'
            if chat_id is not None:
                depth = load(chat_id).get('report_depth') or 'normal'
            if re.search(r'(简单|一句话|只.*结果)', text or ''):
                depth = 'minimal'
            elif re.search(r'(详细|完整技术|深度)', text or ''):
                depth = 'deep'
            elif re.search(r'(战略|规划)', text or ''):
                depth = 'strategy'
            r = render(depth)
            return {**out, 'reply': r.get('reply'), 'result': r}
        except Exception:
            return {**out, **_progress_reply(text)}

    if intent == 'continue':
        return {**out, **_continue_reply(chat_id=chat_id, text=text)}

    if intent == 'matrix':
        try:
            from aos_genesis import matrix_status_zh, matrix_truth
            out['reply'] = matrix_status_zh()
            out['matrix'] = matrix_truth()
            out['ok'] = True
        except Exception as e:
            out['ok'] = False
            out['reply'] = f'MATRIX 状态暂不可用：{e}'
        return out

    if intent == 'handoff':
        return {**out, **_handoff_reply(text)}

    if intent == 'ai_status':
        return {**out, **_ai_status_reply()}

    if intent == 'nodes':
        try:
            from aos_remote import handle_command
            r = handle_command('channels', {})
            # 中文摘要，避免纯 JSON
            ch = r.get('channels') or r
            if isinstance(ch, dict):
                lines = ['八节点 / 通道概况：']
                items = ch.get('nodes') or ch.get('channels') or ch
                if isinstance(items, list):
                    for n in items[:12]:
                        if isinstance(n, dict):
                            lines.append(
                                f"· {n.get('id') or n.get('name')}："
                                f"{'在线' if n.get('online') else '离线'}"
                            )
                        else:
                            lines.append(f'· {n}')
                else:
                    lines.append(str(ch)[:1200])
                out['reply'] = '\n'.join(lines)
            else:
                out['reply'] = str(ch)[:1500]
            out['result'] = r
        except Exception as e:
            out['reply'] = f'节点/通道查询失败：{e}'
        return out

    if intent == 'health':
        return {**out, **_health_reply()}

    if intent == 'pause':
        # LIBERTY：可先暂停自主；整机紧急停止仍需 /stop confirm
        try:
            from aos_liberty_freedom import pause_all
            r = pause_all(by=f'nexus:{source}')
            out['reply'] = (
                (r.get('reply') or '已暂停自主') +
                '\n\n若要紧急停止全部执行链路，请另发：/stop confirm'
            )
        except Exception:
            out['reply'] = (
                '暂停全部属于高影响操作。\n'
                '确认请发送：/stop confirm\n'
                '恢复：/resume confirm'
            )
            out['needs_confirm'] = True
        return out

    if intent == 'features':
        from aos_nexus_features import load, anti_duplication_gate
        reg = load('veltrix-aos')
        n = len(reg.get('features') or {})
        gate = anti_duplication_gate('veltrix-aos', text)
        out['reply'] = (
            f'功能资产登记：{n} 项\n'
            f'防重复门禁决策：{gate.get("decision")} — {gate.get("reason")}'
        )
        out['gate'] = gate
        return out

    if intent == 'memory':
        from aos_nexus_memory import query
        u = query('user_long', limit=8, source='user_stated')
        lines = ['你的明确要求（摘要）：']
        for e in u.get('entries', [])[-6:]:
            c = e.get('content') or {}
            lines.append(f"· {c.get('text') or c.get('key') or str(c)[:80]}")
        out['reply'] = '\n'.join(lines)
        return out

    if intent == 'projects':
        try:
            from aos_projects import list_projects
            ps = list_projects() if callable(list_projects) else []
            if isinstance(ps, dict):
                ps = ps.get('projects') or ps.get('items') or []
            lines = ['项目：'] + [f"· {p.get('id') or p.get('name') or p}" for p in (ps or [])[:20]]
            out['reply'] = '\n'.join(lines) if len(lines) > 1 else '暂无项目注册。'
        except Exception:
            out['reply'] = '项目列表暂不可用；可说「进度」查看 Nexus 状态。'
        return out

    if intent == 'results':
        return {**out, **_results_reply()}

    # default → Goal Engine（未知任务先动态规划，再提交；失败不得用笼统「未受理」掩盖）
    if intent in ('goal', 'new_task', 'novel'):
        speech_act = (liberty_cls or {}).get('speech_act') or out.get('speech_act')
        project_hint = (liberty_cls or {}).get('project_hint')
        open_ended = bool(((liberty_cls or {}).get('slots') or {}).get('open_ended')) or speech_act in (
            'novel', 'compound')

        # 硬门禁：设备连接 / 模块续作 / 查询口语 禁止进入 Goal→budget
        if re.search(
                r'(无线连接|连接\s*iPad|连接\s*iPhone|网关|继续\s*omni|omnivers|omniverse\s*状态)',
                text or '', re.I) or (
                speech_act in ('app_ops', 'computer', 'web_ops') and re.search(
                    r'(iPad|iPhone|Finder|Safari|网关)', text or '', re.I)):
            try:
                import aos_omniverse
                r = aos_omniverse.handle_nl(text, source=source)
                if r.get('reply'):
                    return {**out, **r, 'intent': 'omniverse', 'ok': True,
                            'diverted_from': 'goal_budget_guard'}
            except Exception:
                pass
            out['ok'] = True
            out['intent'] = 'omniverse'
            out['reply'] = (
                '已拦截：这不像工程目标，不会提交到项目预算。\n'
                '若要连 iPad/iPhone，请说「无线连接 iPad」或打开局域网网关页。'
            )
            return out

        unknown_plan = None
        # 仅「真正开放新工程」才走 capability_gap 早退；查询/续话/应用操作不得误杀
        if open_ended or speech_act == 'novel':
            try:
                from aos_liberty_semantic import plan_unknown_task, _heuristic_speech_act
                # 二次校准：口语可能先被标 novel
                recalc = _heuristic_speech_act(text)
                if recalc.get('route_intent') in (
                        'progress', 'continue', 'omniverse', 'chat', 'knowledge',
                        'handoff', 'explore', 'vitalis', 'paradox', 'sentinel'):
                    intent = recalc['route_intent']
                    out['intent'] = intent
                    out['speech_act'] = recalc.get('speech_act')
                    # 跳出 goal 块，改走专用分支：仅允许一次重入
                    if intent != 'goal' and 'reentry' not in str(source or ''):
                        return handle_nl(text, source=f'{source}+reentry', chat_id=chat_id)
                unknown_plan = plan_unknown_task(liberty_cls or {'utterance': text, 'speech_act': speech_act})
                out['unknown_plan'] = unknown_plan
                if (unknown_plan and not unknown_plan.get('executable_candidate')
                        and speech_act in ('novel', 'compound')
                        and not re.search(r'(进度|怎么样|打开|继续|Finder|Safari|状态)', text, re.I)):
                    from aos_liberty_semantic import write_trace, user_facing_block_zh
                    sol = unknown_plan.get('gap') or '缺少可组合能力'
                    reply = user_facing_block_zh(
                        error_code='capability_gap', project_id=project_hint,
                        block='capability_gap', solution=sol)
                    steps = unknown_plan.get('steps') or []
                    if steps:
                        reply += '\n\n我已分析的处理路径：\n' + '\n'.join(
                            f"{s.get('step')}. {s.get('action')}: {s.get('detail') or s.get('top') or ''}"
                            for s in steps[:6])
                    out['ok'] = False
                    out['reply'] = reply
                    out['error'] = 'capability_gap'
                    write_trace(raw=text, voice_stt=None, understanding=liberty_cls or {},
                                route=out, block='capability_gap', error_code='capability_gap',
                                solution=sol)
                    return out
            except Exception:
                pass

        # 防重复门禁（hint 项目优先）
        pid_gate = 'veltrix-aos'
        if project_hint:
            try:
                import aos_projects
                resolved = aos_projects.resolve_project(text, explicit=str(project_hint))
                pid_gate = resolved.get('project_id') or pid_gate
            except Exception:
                pass
        from aos_nexus_features import anti_duplication_gate
        gate = anti_duplication_gate(pid_gate, text)
        if gate.get('decision') == 'reuse':
            out['reply'] = (
                f'检测到已有功能，优先复用而非新建。\n'
                f'原因：{gate.get("reason")}\n'
                f'如需强制重做，请说明迁移方案与验收标准。'
            )
            out['gate'] = gate
            try:
                from aos_nexus_notify import notify
                notify('dupe_risk', '防重复开发', out['reply'], project_id=pid_gate,
                       dedupe_key=f'dupe:{gate.get("reason")}')
            except Exception:
                pass
            return out
        try:
            from aos_goal import submit as goal_submit
            submit_kw = {'enqueue': True, 'auto_run': True}
            if project_hint:
                submit_kw['project_id'] = str(project_hint)
            r = goal_submit(text, **submit_kw)
            if r.get('ok', True):
                prefix = ''
                if unknown_plan and unknown_plan.get('executable_candidate'):
                    prefix = '已按开放语义理解并组合能力受理。\n'
                out['reply'] = prefix + (r.get('message') or r.get('text') or f"已受理目标：{text[:80]}")
                out['ok'] = True
            else:
                from aos_liberty_semantic import write_trace, user_facing_block_zh
                err = r.get('error') or r.get('error_code') or 'goal_rejected'
                # 席位满：已入等待队列，用指挥模块中文+按钮，禁止英文码
                if err in ('project_budget_exhausted', 'parallel_slots_full') or r.get('queued'):
                    out['ok'] = False
                    out['error'] = 'parallel_slots_full'
                    out['error_code'] = 'parallel_slots_full'
                    out['limit_type'] = 'project_parallel_slots'
                    out['project_id'] = r.get('project_id')
                    out['queued'] = bool(r.get('queued'))
                    out['wait_id'] = r.get('wait_id')
                    out['reply'] = r.get('reply') or user_facing_block_zh(
                        error_code='parallel_slots_full',
                        project_id=r.get('project_id'),
                        block='parallel_slots',
                        solution='任务已进入等待队列；席位释放后自动续跑。')
                    out['markup'] = r.get('markup')
                    write_trace(raw=text, voice_stt=None, understanding=liberty_cls or {},
                                route={**out, **r}, block='parallel_slots',
                                error_code='parallel_slots_full',
                                solution=out['reply'][:200])
                else:
                    block = 'permission_gate' if 'perm' in str(err).lower() or '权限' in str(err) else 'goal_submit'
                    out['ok'] = False
                    out['error'] = err
                    out['error_code'] = err
                    out['project_id'] = r.get('project_id')
                    out['reply'] = r.get('reply') or user_facing_block_zh(
                        error_code=err, project_id=r.get('project_id'),
                        block=block, solution=None)
                    write_trace(raw=text, voice_stt=None, understanding=liberty_cls or {},
                                route={**out, **r}, block=block, error_code=err, solution=None)
            out['result'] = r
            out['gate'] = gate
        except Exception as e:
            # fallback remote
            try:
                from aos_remote import handle_command
                r = handle_command(f'/goal {text}')
                out['reply'] = r.get('text') or str(r)[:800]
                out['result'] = r
            except Exception as e2:
                from aos_liberty_semantic import write_trace, user_facing_block_zh
                out['ok'] = False
                out['error'] = f'{e}; {e2}'
                out['reply'] = user_facing_block_zh(
                    error_code='goal_submit_exception', project_id=project_hint,
                    block='goal_submit', solution=f'内部异常：{e}')
                write_trace(raw=text, voice_stt=None, understanding=liberty_cls or {},
                            route=out, block='goal_submit', error_code='goal_submit_exception',
                            solution=str(e2)[:200])
        return out

    # 未知意图：不得冷拒绝——走开放语义规划
    try:
        from aos_liberty_semantic import understand, plan_unknown_task, write_trace, user_facing_block_zh
        u = understand(text, chat_id=chat_id, prefer_ai=True)
        plan = plan_unknown_task(u)
        out['speech_act'] = u.get('speech_act')
        out['unknown_plan'] = plan
        out['reply'] = (
            f'已识别为开放意图「{u.get("speech_act")}」（原分类 {intent}）。\n'
            + user_facing_block_zh(
                error_code='unmapped_intent_routed_open',
                project_id=u.get('project_hint'),
                block='intent_router',
                solution='我不会因表达不在预设列表而拒绝；下面是能力对照与建议路径。')
            + '\n\n' + '\n'.join(
                f"{s.get('step')}. {s.get('action')}: {s.get('detail') or ''}"
                for s in (plan.get('steps') or [])[:6])
        )
        write_trace(raw=text, voice_stt=None, understanding=u, route=out,
                    block='intent_router', error_code='unmapped_intent_routed_open',
                    solution='open_plan')
    except Exception:
        out['reply'] = f'已识别意图 {intent}，暂无专用处理。可再说具体一点，或问「我能做什么」。'
    return out


def _progress_reply(text: str) -> dict:
    lines = ['📊 项目进度汇总', '']
    pid = 'medcore' if re.search(r'medcore', text, re.I) else 'veltrix-aos'
    try:
        from aos_nexus_state import get, recent_events
        st = get(pid)
        lines.append(f'项目：{pid}  v{st.get("version")}')
        lines.append(f'分支：{st.get("branch") or "-"}  提交：{st.get("latest_commit") or "-"}')
        lines.append(f'负责人：{st.get("owner") or "-"}')
        lines.append(f'进行中任务：{len(st.get("tasks_active") or [])}')
        lines.append(f'未完成：{len(st.get("tasks_open") or [])}')
        lines.append(f'测试：{st.get("test_status") or "-"}')
        evs = recent_events(project_id=pid, limit=5).get('events', [])
        if evs:
            lines.append('最近事件：')
            for e in evs:
                lines.append(f"· {e.get('type')} by {e.get('agent')}")
    except Exception as e:
        lines.append(f'状态读取：{e}')
    try:
        from aos_nexus_bus import offline_pending
        lines.append('')
        lines.append('AI 待读消息：')
        for a in ('cursor', 'codex', 'deepseek'):
            lines.append(f'· {a}: {offline_pending(a).get("pending", 0)}')
    except Exception:
        pass
    try:
        from aos_nexus_handoff import list_pending
        n = list_pending(limit=5).get('n', 0)
        lines.append(f'待交接包：{n}')
    except Exception:
        pass
    return {'reply': '\n'.join(lines), 'project_id': pid}


def _continue_reply(chat_id: str | int | None = None, text: str = '') -> dict:
    """结合对话焦点继续；历史交接不得冒充当前目标；优先用户最近活跃模块。"""
    focus = {}
    if chat_id is not None:
        try:
            from aos_liberty_dialog import load as load_dialog
            focus = (load_dialog(chat_id).get('focus') or {})
        except Exception:
            focus = {}

    # 文本点名模块时直接续作，不走交接列表
    if re.search(r'(omniverse|omnivers|OMNIVERSE)', text or '', re.I) or \
            focus.get('last_intent') == 'omniverse':
        try:
            import aos_omniverse
            r = aos_omniverse.handle_nl(
                text if re.search(r'omni', text or '', re.I) else '继续 OMNIVERSE',
                source='nexus_continue')
            if r.get('reply'):
                return {**r, 'intent': 'omniverse', 'continued_from': 'omniverse_focus',
                        'ok': True}
        except Exception:
            pass

    # 有明确焦点：直接延续，不追问；绝不默认抛历史 Cursor↔Codex 交接
    if focus.get('task_id') or focus.get('last_intent') in (
            'goal', 'omniverse', 'vitalis', 'paradox', 'titan', 'progress', 'budget'):
        label = focus.get('task_id') or focus.get('project_id') or focus.get('last_intent')
        # 若焦点是模块名，尝试真正续跑
        li = focus.get('last_intent')
        if li in ('omniverse', 'vitalis', 'paradox'):
            try:
                mod = __import__('aos_' + li)
                r = mod.handle_nl('继续', source='nexus_continue_focus')
                if r.get('reply'):
                    return {**r, 'intent': li, 'continued_from': 'dialog_focus_exec', 'ok': True}
            except Exception:
                pass
        return {
            'reply': (
                f'按最近上下文继续：{label}\n'
                f'焦点意图={focus.get("last_intent")} 项目={focus.get("project_id") or "-"}\n'
                f'若不是这项，请直接说明新目标（不会沿用过期交接）。'
            ),
            'options': [{'id': 'focus', 'label': str(label)}],
            'focus': focus,
            'continued_from': 'dialog_focus',
            'ok': True,
        }

    options = []
    try:
        from aos_nexus_state import get
        for pid in ('veltrix-aos', 'medcore'):
            st = get(pid)
            open_t = st.get('tasks_open') or st.get('tasks_active') or []
            # 过滤已完成/过期标记
            live = [t for t in open_t if isinstance(t, dict)
                    and (t.get('status') or 'open') not in ('done', 'completed', 'cancelled')]
            if live or (open_t and not any(isinstance(t, dict) for t in open_t)):
                n = len(live) if live else len(open_t)
                options.append({
                    'id': pid,
                    'label': f'继续活跃任务 {pid}（{n} 项 · {st.get("branch") or "no-branch"}）',
                    'kind': 'active',
                })
    except Exception:
        pass

    # 历史交接仅在用户明确提交接时展示，绝不作为默认继续选项
    handoff_opts = []
    if re.search(r'(交接|handoff|接手|接管)', text or '', re.I):
        try:
            from aos_nexus_handoff import list_pending
            for h in list_pending(limit=3).get('handoffs', []):
                handoff_opts.append({
                    'id': f"handoff:{h.get('id')}",
                    'label': f"（历史交接）{h.get('from')}→{h.get('to')}: {(h.get('2_goal') or '')[:40]}",
                    'kind': 'stale_handoff',
                })
        except Exception:
            pass

    if options and len(options) == 1 and not handoff_opts:
        return {'reply': f'继续活跃项：{options[0]["label"]}', 'options': options,
                'continued_from': 'active_task', 'ok': True}

    if not options and not handoff_opts:
        # 默认推进 OMNIVERSE（用户主线），而非抛交接
        try:
            import aos_omniverse
            r = aos_omniverse.handle_nl('继续 OMNIVERSE', source='nexus_continue_default')
            if r.get('reply'):
                return {**r, 'intent': 'omniverse', 'continued_from': 'default_omniverse',
                        'ok': True}
        except Exception:
            pass
        return {'reply': '没有找到明确的活跃任务。可说「继续 OMNIVERSE」或直接给新目标。',
                'options': [], 'ok': True}

    lines = ['可继续的活跃任务：'] if options else ['暂无活跃任务。']
    for i, o in enumerate(options, 1):
        lines.append(f'{i}. {o["label"]}')
    if handoff_opts:
        lines.append('')
        lines.append('另有待处理交接（不会自动当作当前目标）：')
        for j, o in enumerate(handoff_opts, 1):
            lines.append(f'H{j}. {o["label"]}')
    lines.append('有明确上下文时我会直接执行；仅在多项并列时请你选一下。')
    return {'reply': '\n'.join(lines), 'options': options + handoff_opts, 'ok': True}


def _handoff_reply(text: str) -> dict:
    from aos_nexus_handoff import (
        create_pack, list_pending, accept, inline_keyboard, get as get_handoff,
        handle_callback,
    )
    # 接受/查看待交接（NL）
    m_acc = re.search(r'(接受交接|接手交接|确认交接)\s*([A-Za-z0-9\-]+)?', text or '')
    if m_acc:
        hid = (m_acc.group(2) or '').strip()
        if not hid:
            pending = list_pending(limit=3)
            return {
                'reply': '请指定交接包 ID，或点按钮接受。',
                'markup': inline_keyboard(pending.get('handoffs') or []),
                'ok': True,
            }
        g = get_handoff(hid)
        if not g.get('ok'):
            return {'reply': f'未找到交接包 {hid}', 'ok': False}
        to_a = g['pack'].get('to') or 'codex'
        r = accept(hid, by_agent=to_a, note='nl_accept')
        return {
            'reply': (
                f"已接受 {hid}（{g['pack'].get('from')}→{to_a}）"
                if r.get('ok') else f"接受失败：{r.get('error')}"
            ),
            'result': r, 'markup': inline_keyboard(), 'ok': bool(r.get('ok')),
        }
    if re.search(r'(待交接|交接列表|有哪些交接)', text or ''):
        return {**handle_callback('ho:list:'), 'intent': 'handoff'}

    agents = _detect_agents(text)
    to_a = agents.get('to') or 'codex'
    from_a = agents.get('from') or 'cursor'
    if from_a == to_a:
        to_a = 'codex' if from_a != 'codex' else 'cursor'
    # 若已有 pending 给目标 AI，优先提示（带按钮，不默默新建）
    pending = list_pending(to_agent=to_a, limit=3).get('handoffs') or []
    if pending and re.search(r'刚才|未完成|上次|列表|查看', text or ''):
        h = pending[0]
        return {
            'reply': (
                f'已定位待交接：{h.get("id")}\n'
                f'{h.get("from")} → {h.get("to")}\n'
                f'目标：{h.get("2_goal")}\n'
                f'可点下方按钮接受/查看，或说「接受交接 {h.get("id")}」。'
            ),
            'handoff': h,
            'markup': inline_keyboard(pending),
            'ok': True,
        }
    r = create_pack(
        from_agent=from_a, to_agent=to_a, project_id='veltrix-aos',
        user_request=text, goal=f'接管：{text[:120]}',
        done=['用户请求转交'], remaining=['读取交接包', '核对代码', '继续未完成工作'],
        cwd=str(Path(__file__).resolve().parent),
        next_steps=['读取交接包', '更新 Project State', '继续实现'],
        acceptance=['不重复已完成部分', '更新功能资产', '回写证据'],
        user_constraints=['不扩大授权', '不写密钥', '不启动日常 MedCore'],
    )
    if not r.get('ok'):
        return {'reply': f'交接失败：{r.get("error")}', 'result': r, 'ok': False}
    pack = r['pack']
    return {
        'reply': (
            f'已生成交接包 {pack["id"]}\n'
            f'{from_a} → {to_a}\n'
            f'接管者请先读交接包再改代码；租约转移前原执行者应停止写入。\n'
            f'可点下方按钮接受或查看详情。'
        ),
        'result': r,
        'markup': inline_keyboard([pack]),
        'ok': True,
    }


def _ai_status_reply() -> dict:
    lines = ['🤖 AI 工作状态', '']
    try:
        from aos_nexus_bus import offline_pending, receive
        for a in ('cursor', 'codex', 'deepseek'):
            pend = offline_pending(a).get('pending', 0)
            lines.append(f'· {a}: 待读消息 {pend}')
    except Exception as e:
        lines.append(str(e))
    try:
        from aos_nexus_handoff import list_pending
        for h in list_pending(limit=5).get('handoffs', []):
            lines.append(f"  交接待接受：{h.get('from')}→{h.get('to')} {h.get('id')}")
    except Exception:
        pass
    return {'reply': '\n'.join(lines)}


def _health_reply() -> dict:
    lines = ['🖥️ 系统健康（只读建议，不会擅自关机）', '']
    try:
        import resources
        snap = resources.snapshot()
        if isinstance(snap, dict):
            keys = ('pressure', 'mem_percent', 'swap_percent', 'cpu_percent',
                    'pageouts', 'load', 'note', 'level')
            compact = {k: snap.get(k) for k in keys if k in snap}
            if not compact:
                compact = {k: snap[k] for k in list(snap)[:10]}
            lines.append(json.dumps(compact, ensure_ascii=False)[:900])
    except Exception as e:
        lines.append(f'资源快照暂不可用：{e}')
    lines.append('')
    lines.append('建议：可关闭空闲浏览器标签、暂停非必要 VM；HARD_RISK/重启仍需审批。')
    return {'reply': '\n'.join(lines)}


def _results_reply() -> dict:
    base = ROOT / 'aos' / 'receipts'
    lines = ['最新成果目录：']
    if base.is_dir():
        dirs = sorted([p.name for p in base.iterdir() if p.is_dir()], reverse=True)[:12]
        for d in dirs:
            lines.append(f'· {d}')
    else:
        lines.append('（暂无）')
    return {'reply': '\n'.join(lines)}


# ── 工作台 ──────────────────────────────────────────────────

def workbench() -> dict:
    from aos_nexus_notify import capability_catalog
    wb = {
        'schema': 'veltrix.nexus.workbench/v1',
        'at': now(),
        'title': 'VELTRIX 工作台',
        'now_doing': [],
        'ais_working': [],
        'projects_done': [],
        'tasks_open': [],
        'needs_decision': [],
        'capabilities': capability_catalog().get('capabilities', [])[:15],
        'suggest_next': [],
        'quick_actions': [
            {'id': 'new_task', 'label': '新建任务', 'example': '帮我做一个…'},
            {'id': 'continue', 'label': '继续上次工作', 'example': '继续昨天的工作'},
            {'id': 'projects', 'label': '查看全部项目', 'example': '有哪些项目'},
            {'id': 'ai', 'label': '查看 AI 进度', 'example': 'AI 状态怎么样'},
            {'id': 'results', 'label': '查看项目成果', 'example': '最新成果'},
            {'id': 'handoff', 'label': '转交任务', 'example': '让 Codex 接手 Cursor 的任务'},
            {'id': 'health', 'label': '检查系统健康', 'example': '检查一下我的电脑'},
            {'id': 'approve', 'label': '查看待审批', 'example': '有哪些待审批'},
            {'id': 'pause', 'label': '暂停全部任务', 'example': '暂停全部'},
            {'id': 'help', 'label': '使用帮助', 'example': '你现在能帮我做什么？'},
        ],
        'nl_box': True,
    }
    try:
        from aos_nexus_state import get, recent_events
        for pid in ('veltrix-aos', 'medcore'):
            st = get(pid)
            if st.get('tasks_active'):
                wb['now_doing'].extend([{'project': pid, 'task': t} for t in st['tasks_active'][:3]])
            if st.get('tasks_open'):
                wb['tasks_open'].extend([{'project': pid, 'task': t} for t in st['tasks_open'][:5]])
            if st.get('features_done'):
                wb['projects_done'].append({'project': pid, 'n': len(st['features_done'])})
        for e in recent_events(limit=5).get('events', []):
            if e.get('type') in ('handoff.requested', 'task.blocked'):
                wb['needs_decision'].append(e)
    except Exception:
        pass
    try:
        from aos_nexus_bus import offline_pending
        for a in ('cursor', 'codex', 'deepseek'):
            wb['ais_working'].append({'agent': a, 'pending_msg': offline_pending(a).get('pending', 0)})
    except Exception:
        pass
    cont = _continue_reply(text='')
    for o in (cont.get('options') or [])[:3]:
        wb['suggest_next'].append(o.get('label'))
    if not wb['suggest_next']:
        wb['suggest_next'] = ['问我：你现在能帮我做什么？', '查看项目进度', '转交未完成任务']
    _write(WB, wb)
    return {'ok': True, 'workbench': wb, 'path': str(WB)}


def bootstrap() -> dict:
    """N0 后种子：记忆、功能资产、状态、通知策略。"""
    steps = {}
    from aos_nexus_memory import seed_defaults
    steps['memory'] = seed_defaults()
    from aos_nexus_features import seed_veltrix_features, upsert
    steps['features'] = seed_veltrix_features()
    # 标记 Nexus 模块为 implemented
    for name, desc, mod in [
        ('Nexus Agent Bus', '三 AI 持久消息', 'aos_nexus_bus.py'),
        ('Nexus Shared Memory', '六层共享记忆', 'aos_nexus_memory.py'),
        ('Nexus Handoff', '标准化六向交接', 'aos_nexus_handoff.py'),
        ('Feature Registry', '功能资产与防重复', 'aos_nexus_features.py'),
        ('Nexus Human Link', '自然语言意图与工作台', 'aos_nexus.py'),
    ]:
        upsert('veltrix-aos', name=name, description=desc, module=mod,
               files=[mod], status='implemented', requirement_source='夜莺')
    from aos_nexus_state import update, emit, sync_from_git
    bridge = Path(__file__).resolve().parent
    steps['state'] = update('veltrix-aos', {
        'owner': 'nexus',
        'tasks_active': ['夜莺 N1-N8'],
        'features_wip': ['Nexus'],
    }, agent='system')
    sync_from_git('veltrix-aos', bridge, agent='system')
    emit('memory.updated', project_id='veltrix-aos', agent='system',
         payload={'wave': 'nexus-bootstrap'})
    steps['workbench'] = workbench()
    from aos_nexus_notify import policy
    steps['notify_policy'] = policy()
    rec = {'at': now(), 'steps': {k: (v.get('ok') if isinstance(v, dict) else True) for k, v in steps.items()}}
    _write(RECEIPTS / 'bootstrap.json', rec)
    return {'ok': True, 'steps': steps, 'receipt': str(RECEIPTS / 'bootstrap.json')}


if __name__ == '__main__':
    import sys
    cmd = (sys.argv[1] if len(sys.argv) > 1 else 'help').strip()
    if cmd == 'bootstrap':
        print(json.dumps(bootstrap(), ensure_ascii=False, indent=2))
    elif cmd == 'workbench':
        print(json.dumps(workbench(), ensure_ascii=False, indent=2))
    elif cmd == 'nl':
        text = ' '.join(sys.argv[2:]) or '你现在能帮我做什么？'
        print(json.dumps(handle_nl(text), ensure_ascii=False, indent=2))
    else:
        print(json.dumps(handle_nl(cmd + (' ' + ' '.join(sys.argv[2:]) if len(sys.argv) > 2 else '')),
                         ensure_ascii=False, indent=2))
