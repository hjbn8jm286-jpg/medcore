#!/usr/bin/env python3
"""VELTRIX LIBERTY · 开放式语义中枢（非命令白名单上限）。

职责：
- 语音/口语纠错（词表 + 上下文）
- 言语行为（speech_act）开放分类
- 未知任务：能力发现 → 组合方案 → 不假装执行
- 拒绝/阻塞结构化追踪（不得用统一错误码掩盖）
"""
from __future__ import annotations

import hashlib
import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
TRACE = ROOT / 'aos' / 'liberty' / 'nl_trace'
CACHE = ROOT / 'aos' / 'liberty' / 'semantic_cache'

# 开放言语行为（可扩展；非封闭白名单上限）
SPEECH_ACTS = (
    'chat', 'knowledge', 'project_query', 'engineering', 'computer', 'app_ops',
    'web_ops', 'strategy', 'explore', 'takeover', 'modify', 'compound', 'novel',
    'continue', 'clarify', 'system',
)

# 词表纠错：转写噪声 → 规范名
VOICE_LEXICON = {
    'OMNIVERSE': [
        'omnivers', 'omni verse', 'omniverse', '欧米维斯', '全宇宙', '多元宇宙',
        'o m n i v e r s e', 'omni-verse',
    ],
    'VELTRIX': ['veltrix', '维特里克斯', '威特里克斯', '维尔特里克斯', 'velt rix'],
    'MedCore': ['medcore', 'med core', '麦德科', '梅德科', 'mad core', 'medkor'],
    'PARADOX': ['paradox', '平行世界', '悖论'],
    'VITALIS': ['vitalis', '生命态', '气血'],
    'LIBERTY': ['liberty', '自由层'],
    'Codex': ['codex', '扣打克斯', '扣得克斯', 'code x', 'kodex'],
    'Cursor': ['cursor', '光标', 'curser', 'cursr', 'curs or'],
    'DeepSeek': ['deepseek', 'deep seek', '深度求索', '迪普西克', 'deep sick'],
    'TITAN': ['titan', '泰坦'],
    'CORTEX': ['cortex', '皮层'],
    'SENTINEL': ['sentinel', '哨兵'],
    'Nexus': ['nexus', '奈克萨斯'],
}


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def repair_voice_text(text: str, *, ctx: str = '') -> dict:
    """语音/口语纠错层：不直接把 STT 当最终指令。"""
    raw = (text or '').strip()
    fixed = raw
    hits = []
    # 打散字母拼回（o m n i → omni）
    fixed2 = re.sub(r'\b([a-zA-Z])(?:\s+[a-zA-Z]){2,}\b',
                    lambda m: m.group(0).replace(' ', ''), fixed)
    if fixed2 != fixed:
        hits.append({'rule': 'spaced_letters', 'from': fixed, 'to': fixed2})
        fixed = fixed2
    for canon, alts in VOICE_LEXICON.items():
        # 已含规范名则不再用短别名二次替换（避免 omnivers⊂omniverse → OMNIVERSEE）
        if re.search(rf'\b{re.escape(canon)}\b', fixed, flags=re.I) or canon in fixed:
            continue
        for a in sorted(alts, key=len, reverse=True):
            if not a or a.lower() == canon.lower():
                continue
            # 单词边界优先；中文别名用直接包含
            if re.search(r'[a-zA-Z]', a):
                rx = re.compile(rf'(?<![a-zA-Z]){re.escape(a)}(?![a-zA-Z])', re.I)
            else:
                rx = re.compile(re.escape(a), re.I)
            if rx.search(fixed):
                nf = rx.sub(canon, fixed)
                if nf != fixed:
                    hits.append({'rule': 'lexicon', 'canon': canon, 'alt': a})
                    fixed = nf
                    break
    # 上下文指代轻修
    if ctx and re.search(r'(刚才那个|那个不行|换一种|接着|继续)', fixed):
        hits.append({'rule': 'context_ref'})
    low_conf = bool(hits) and len(raw) > 0 and fixed.lower() == raw.lower() and len(raw) < 8
    return {
        'ok': True,
        'raw': raw,
        'repaired': fixed,
        'changed': fixed != raw,
        'hits': hits[:12],
        'needs_confirm': low_conf and bool(re.search(r'(打开|删除|停止|支付|部署)', fixed)),
        'at': now(),
    }


def _heuristic_speech_act(text: str, ctx: str = '') -> dict:
    t = (text or '').strip()
    low = t.lower()

    if not t:
        return {'speech_act': 'clarify', 'confidence': 0.9, 'route_intent': 'clarify'}

    # 预算可视化 / 阻塞查询 — 不得进 Goal
    if re.search(
            r'(还有多少预算|查看预算|预算.*(多少|情况|用完)|哪个.*额度|'
            r'为什么不执行|阻塞原因|等待队列|被阻塞的任务|'
            r'暂停其他任务.*优先|优先执行我的)', t):
        return {'speech_act': 'project_query', 'confidence': 0.95, 'route_intent': 'budget',
                'slots': {'budget_console': True}}

    # 设备无线连接 / 网关 — 绝不能进 Goal 引擎（先于「继续」泛匹配）
    if re.search(
            r'(无线连接|无线接入|连接\s*iPad|连接\s*iPhone|iPad\s*连接|iPhone\s*连接|'
            r'配对\s*iPad|配对\s*iPhone|网关地址|打开网关|给\s*iPad|iPad\s*无线)', t, re.I):
        return {'speech_act': 'app_ops', 'confidence': 0.96, 'route_intent': 'omniverse',
                'slots': {'device_link': True}}

    # 「继续 OMNIVERSE/模块」优先模块续作，禁止当新 goal（含语音碎片 omnivers）
    if re.search(r'(继续|接着|赶快).*(omniverse|omnivers|OMNIVERSE|vitalis|paradox|liberty|matrix)', t, re.I) or \
            re.search(r'(omniverse|omnivers|OMNIVERSE|vitalis|paradox).*(继续|接着|状态|升级)', t, re.I):
        for name, intent in (
            ('omniverse', 'omniverse'), ('omnivers', 'omniverse'),
            ('vitalis', 'vitalis'), ('paradox', 'paradox'),
            ('matrix', 'omniverse'), ('liberty', 'progress'),
        ):
            if name.lower() in t.lower():
                return {'speech_act': 'system', 'confidence': 0.95, 'route_intent': intent,
                        'slots': {'continue_module': True},
                        'project_hint': 'veltrix'}

    # 「赶快给我继续」等催促续作 — 绑定最近活跃，禁止当新工程目标
    if re.search(
            r'(赶快|赶紧|马上|立刻).*(继续|接着)|给我继续|继续干|接着干|'
            r'^继续$|^接着$|^继续吧$|^接着做$', t) and len(t) <= 24:
        return {'speech_act': 'continue', 'confidence': 0.94, 'route_intent': 'continue',
                'slots': {'followup': True, 'urgent': True}}

    # 连续对话（可组合：「刚才那个不行换一种方法」）
    if re.search(
            r'(继续|接着(做|干)?|换一种(方法)?|让他们自己研究|刚才那个不行|那个不行|'
            r'换个法子|路线不通)', t) and len(t) <= 40 and not re.search(
            r'(开发|修复|部署)', t):
        return {'speech_act': 'continue', 'confidence': 0.92, 'route_intent': 'continue',
                'slots': {'followup': True}}

    # 普通闲聊 / 寒暄 — 绝不能进 Goal（GENESIS P0）
    if re.search(
            r'(你好|谢谢|早上好|晚安|在吗|哈哈|呵呵|嗨|嘿|'
            r'随便聊聊|聊聊天|没事|随便说说|搭个话|你会聊天吗|'
            r'今天怎么样|辛苦了)[。.!！]?$', t) or (
            len(t) <= 10 and re.search(r'^(嗯|哦|好的|行|ok|OK|收到)$', t)):
        return {'speech_act': 'chat', 'confidence': 0.92, 'route_intent': 'chat'}

    if re.search(r'(什么是|怎么理解|解释一下|为什么|原理|knowledge)', t, re.I) and not re.search(
            r'(开发|修复|部署|打开应用|不执行)', t):
        return {'speech_act': 'knowledge', 'confidence': 0.8, 'route_intent': 'knowledge'}

    if re.search(
            r'(进度|状态|怎么样了|做到哪|项目.*如何|还剩什么|推进到哪|瞅一眼.*推进|'
            r'这阵子|干了啥|顺不顺)', t):
        return {'speech_act': 'project_query', 'confidence': 0.88, 'route_intent': 'progress'}

    if re.search(r'(接手|接管|handoff|转交)', t, re.I):
        return {'speech_act': 'takeover', 'confidence': 0.9, 'route_intent': 'handoff'}

    if re.search(r'(改成|修改目标|换个方案|调整计划|不要那样)', t) and not re.search(
            r'(换一种|换个法子)', t):
        return {'speech_act': 'modify', 'confidence': 0.82, 'route_intent': 'goal',
                'slots': {'modify': True}}

    if re.search(
            r'(打开应用|启动\s*(Safari|Finder|Notes|TextEdit)|'
            r'打开\s*(Safari|Finder|Notes|TextEdit|备忘录)|'
            r'(拉起来|弄出来|打开一下).{0,12}(Safari|Finder|Notes|TextEdit|备忘录)|'
            r'(Safari|Finder|Notes|TextEdit|备忘录).{0,12}(拉起来|弄出来|打开)|'
            r'把\s*(Safari|Finder|Notes|TextEdit|备忘录))',
            t, re.I):
        return {'speech_act': 'app_ops', 'confidence': 0.9, 'route_intent': 'omniverse'}

    if re.search(r'(打开网站|浏览|搜索网页|notion|browser)', t, re.I):
        return {'speech_act': 'web_ops', 'confidence': 0.85, 'route_intent': 'omniverse'}

    if re.search(r'(打开|关闭).*(窗口|文件|终端|finder)|电脑上|本机执行|给电脑', t, re.I):
        return {'speech_act': 'computer', 'confidence': 0.85, 'route_intent': 'omniverse'}

    if re.search(r'(战略|长期规划|路线图|能力缺口|roadmap)', t, re.I):
        return {'speech_act': 'strategy', 'confidence': 0.86, 'route_intent': 'report_depth',
                'slots': {'depth': 'strategy'}}

    if re.search(r'(探索|研究新技术|隔离实验|自主调研)', t):
        return {'speech_act': 'explore', 'confidence': 0.86, 'route_intent': 'explore'}

    if re.search(r'(并且|然后|同时|既要|又要|复合|一边.*一边)', t) and len(t) > 16:
        return {'speech_act': 'compound', 'confidence': 0.78, 'route_intent': 'goal',
                'slots': {'compound': True}}

    if re.search(r'(开发|实现|修复|重构|排查|写代码|工程|bug|测试失败)', t, re.I):
        return {'speech_act': 'engineering', 'confidence': 0.84, 'route_intent': 'goal'}

    if re.search(r'(omniverse|omnivers|vitalis|paradox|liberty|sentinel|cortex|titan|matrix)', t, re.I):
        for name, intent in (
            ('omniverse', 'omniverse'), ('omnivers', 'omniverse'),
            ('vitalis', 'vitalis'), ('paradox', 'paradox'),
            ('sentinel', 'sentinel'), ('cortex', 'cortex'), ('titan', 'titan'),
            ('matrix', 'omniverse'),
        ):
            if name in low:
                return {'speech_act': 'system', 'confidence': 0.9, 'route_intent': intent,
                        'project_hint': 'veltrix', 'slots': {'continue_module': True}}
        return {'speech_act': 'system', 'confidence': 0.8, 'route_intent': 'omniverse',
                'project_hint': 'veltrix'}

    # 未匹配预设 → 开放 novel（不得直接拒绝）
    return {'speech_act': 'novel', 'confidence': 0.62, 'route_intent': 'goal',
            'slots': {'open_ended': True}, 'via': 'open_novel'}


def _ai_speech_act(text: str, ctx: str) -> dict | None:
    try:
        import ai_hub
        if not ai_hub.ADAPTERS_BY_ID['deepseek'].automatic_ready():
            return None
    except Exception:
        return None

    key = hashlib.sha256(('sa|' + text + '|' + ctx[-400:]).encode()).hexdigest()[:16]
    cp = CACHE / f'{key}.json'
    if cp.is_file():
        try:
            return json.loads(cp.read_text(encoding='utf-8')).get('result')
        except Exception:
            pass

    prompt = (
        '你是 VELTRIX 开放语义分析器。只输出一行 JSON。\n'
        f'speech_act 可选：{",".join(SPEECH_ACTS)}（可新增合理值，不要因未见过就拒绝）\n'
        '字段：speech_act, confidence(0-1), route_hint(string), project_hint(string|null),\n'
        'slots(object), clarify(string|null), summary_zh(string)\n'
        '区分闲聊/知识/工程/电脑操作/应用/网站/战略/探索/接管/修改/复合/全新任务。\n'
        '有实质歧义才 clarify。不得把未知任务硬塞进无关项目。\n'
        f'<context>\n{ctx[-1000:]}\n</context>\n'
        f'<utterance>\n{text}\n</utterance>'
    )
    try:
        task = ai_hub.new_adapter_task(
            'deepseek', prompt, [], mode='read-only', timeout=50, project='liberty-semantic')
        ai_hub.run_deepseek_headless(task)
        out = task.get('output') or ''
        m = re.search(r'\{.*\}', out, re.S)
        if not m:
            return None
        data = json.loads(m.group(0))
        act = data.get('speech_act') or 'novel'
        if act not in SPEECH_ACTS:
            act = 'novel'
        result = {
            'speech_act': act,
            'confidence': float(data.get('confidence') or 0.7),
            'route_intent': _map_route(act, data.get('route_hint')),
            'project_hint': data.get('project_hint'),
            'slots': data.get('slots') or {},
            'clarify': data.get('clarify'),
            'summary_zh': data.get('summary_zh'),
            'via': 'deepseek_semantic',
        }
        CACHE.mkdir(parents=True, exist_ok=True, mode=0o700)
        cp.write_text(json.dumps({'at': now(), 'result': result}, ensure_ascii=False, indent=2) + '\n',
                      encoding='utf-8')
        try:
            cp.chmod(0o600)
        except OSError:
            pass
        return result
    except Exception:
        return None


def _map_route(speech_act: str, hint: str | None) -> str:
    hint = (hint or '').strip().lower()
    table = {
        'chat': 'chat', 'knowledge': 'knowledge', 'project_query': 'progress',
        'engineering': 'goal', 'computer': 'omniverse', 'app_ops': 'omniverse',
        'web_ops': 'omniverse', 'strategy': 'report_depth', 'explore': 'explore',
        'takeover': 'handoff', 'modify': 'goal', 'compound': 'goal', 'novel': 'goal',
        'continue': 'continue', 'clarify': 'clarify', 'system': 'goal',
    }
    if hint in (
        'progress', 'continue', 'goal', 'omniverse', 'vitalis', 'paradox', 'titan',
        'cortex', 'sentinel', 'handoff', 'explore', 'help', 'menu', 'clarify',
        'chat', 'knowledge', 'budget',
    ):
        return hint
    return table.get(speech_act, 'goal')


def understand(text: str, *, chat_id: str | int | None = None,
               voice: bool = False, prefer_ai: bool = True) -> dict:
    """完整语义理解：纠错 → 言语行为 → 路由提示。"""
    ctx = ''
    if chat_id is not None:
        try:
            from aos_liberty_dialog import context_blob, resolve_followup_refs
            ctx = context_blob(chat_id)
            text = resolve_followup_refs(text, chat_id)
        except Exception:
            pass

    repair = repair_voice_text(text, ctx=ctx) if voice or True else {
        'raw': text, 'repaired': text, 'changed': False, 'hits': [], 'needs_confirm': False,
    }
    utterance = repair.get('repaired') or text

    h = _heuristic_speech_act(utterance, ctx)
    ai = _ai_speech_act(utterance, ctx) if prefer_ai else None

    chosen = h
    if ai and ai.get('confidence', 0) >= 0.55:
        # 强启发式的 continue/chat/app 不被 AI 覆盖
        if h.get('confidence', 0) >= 0.9 and (
                h.get('speech_act') in ('continue', 'chat', 'app_ops', 'takeover', 'system')
                or h.get('route_intent') in ('budget', 'omniverse', 'continue', 'vitalis', 'paradox')):
            chosen = h
        elif ai.get('confidence', 0) >= h.get('confidence', 0):
            chosen = {**h, **ai, 'via': ai.get('via') or 'ai'}
            # 保留强启发式的路由，避免 AI 把「继续 OMNIVERSE」打回 goal
            if h.get('confidence', 0) >= 0.93 and h.get('route_intent') not in (None, 'goal'):
                chosen['route_intent'] = h['route_intent']
                chosen['speech_act'] = h.get('speech_act') or chosen.get('speech_act')
                if h.get('project_hint'):
                    chosen['project_hint'] = h['project_hint']
                if h.get('slots'):
                    chosen['slots'] = {**(chosen.get('slots') or {}), **h['slots']}
        else:
            chosen = {**ai, **{k: h[k] for k in h if k not in ai}, 'via': 'heuristic_over_ai'}

    if chosen.get('clarify') and chosen.get('confidence', 1) < 0.65:
        chosen = dict(chosen)
        chosen['route_intent'] = 'clarify'
        chosen['speech_act'] = 'clarify'

    return {
        'ok': True,
        'utterance_raw': text,
        'utterance': utterance,
        'repair': repair,
        'speech_act': chosen.get('speech_act') or 'novel',
        'confidence': chosen.get('confidence') or 0.5,
        'route_intent': chosen.get('route_intent') or 'goal',
        'project_hint': chosen.get('project_hint'),
        'slots': chosen.get('slots') or {},
        'clarify': chosen.get('clarify'),
        'summary_zh': chosen.get('summary_zh'),
        'via': chosen.get('via') or h.get('via') or 'heuristic',
        'at': now(),
    }


def discover_capabilities(query: str) -> dict:
    """查询能力注册表（诚实：缺什么就说缺什么）。"""
    caps = []
    try:
        from aos_nexus_notify import capability_catalog
        cat = capability_catalog()
        for c in cat.get('capabilities') or []:
            caps.append({
                'id': c.get('id') or c.get('name'),
                'name': c.get('name'),
                'status': c.get('status'),
                'example': c.get('example'),
            })
    except Exception as e:
        return {'ok': False, 'error': str(e)[:160], 'capabilities': []}

    q = (query or '').lower()
    scored = []
    for c in caps:
        blob = f"{c.get('id')} {c.get('name')} {c.get('example')}".lower()
        score = sum(1 for tok in re.findall(r'[\w\u4e00-\u9fff]+', q) if tok and tok in blob)
        scored.append({**c, 'score': score})
    scored.sort(key=lambda x: -x['score'])
    return {
        'ok': True,
        'capabilities': scored[:16],
        'n': len(caps),
        'matched': [c for c in scored if c['score'] > 0][:8],
    }


def plan_unknown_task(understanding: dict) -> dict:
    """未知任务动态处理：理解 → 能力 → 方案（不自动越权执行）。"""
    text = understanding.get('utterance') or ''
    caps = discover_capabilities(text)
    matched = caps.get('matched') or []
    steps = [
        {'step': 1, 'action': 'understand', 'detail': understanding.get('summary_zh')
         or f"言语行为={understanding.get('speech_act')}"},
        {'step': 2, 'action': 'capability_lookup', 'matched_n': len(matched),
         'top': [m.get('name') for m in matched[:5]]},
    ]
    if matched:
        steps.append({
            'step': 3, 'action': 'compose',
            'detail': '可尝试组合已有能力完成；需独立权限/风险/预算检查后执行',
            'tools': [m.get('id') for m in matched[:5]],
        })
        executable = True
        gap = None
    else:
        steps.append({
            'step': 3, 'action': 'gap',
            'detail': '能力注册表中暂无高相关项；不可假装已执行',
        })
        executable = False
        gap = '缺少与该目标直接匹配的已注册能力；可补充适配器或授权探索预算做隔离实验'
        steps.append({
            'step': 4, 'action': 'propose',
            'detail': '建议：说明期望结果与可用工具；或说「开展隔离实验」在预算内探索',
        })

    # 三 AI 协助提示（不替代安全检查）
    steps.append({
        'step': 5, 'action': 'multi_ai_option',
        'detail': '复杂语义可由 Codex/Cursor/DeepSeek 联合解析；仍须独立安全与预算门禁',
    })

    return {
        'ok': True,
        'executable_candidate': executable,
        'gap': gap,
        'steps': steps,
        'capabilities': caps,
        'speech_act': understanding.get('speech_act'),
        'at': now(),
    }


def write_trace(*, raw: str, voice_stt: str | None, understanding: dict,
                route: dict, block: str | None = None, error_code: str | None = None,
                solution: str | None = None) -> dict:
    """未受理/分歧追踪：用户中文说明 + 完整技术证据。"""
    TRACE.mkdir(parents=True, exist_ok=True, mode=0o700)
    tid = 'NL-' + uuid.uuid4().hex[:12]
    doc = {
        'schema': 'veltrix.liberty.nl_trace/v1',
        'id': tid,
        'at': now(),
        'raw_user_message': (raw or '')[:2000],
        'voice_stt': (voice_stt or '')[:2000] if voice_stt else None,
        'understanding': understanding,
        'intent': (understanding or {}).get('route_intent'),
        'speech_act': (understanding or {}).get('speech_act'),
        'project_hint': (understanding or {}).get('project_hint'),
        'project_matched': (route or {}).get('project_id'),
        'route_result': {k: route.get(k) for k in (
            'ok', 'intent', 'error', 'error_code', 'project_id', 'reply') if k in (route or {})},
        'block_stage': block,
        'error_code': error_code or (route or {}).get('error'),
        'solution_zh': solution,
    }
    path = TRACE / f'{tid}.json'
    path.write_text(json.dumps(doc, ensure_ascii=False, indent=2, default=str) + '\n', encoding='utf-8')
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return doc


def user_facing_block_zh(*, error_code: str | None, project_id: str | None,
                         block: str | None, solution: str | None) -> str:
    """用户端自然中文；失败五类分流。禁止甩英文错误码。"""
    code = error_code or 'unknown'
    # GENESIS：统一经失败分类器，再按类出文案
    try:
        from aos_genesis import classify_failure, failure_zh
        fcls = classify_failure(error_code=code, block=block)
    except Exception:
        fcls = {'failure_class': 'exec_fail', 'zh': '执行异常', 'user_action': '请换种说法或查看进度'}

    if fcls.get('failure_class') == 'resource_limit' or code in (
            'project_budget_exhausted', 'parallel_slots_full', 'project_budget_or_gate'):
        try:
            from aos_budget_director import snapshot, explain_zh, classify_block
            snap = snapshot()
            cls = classify_block('parallel_slots_full')
            body = (
                f'暂时无法立刻执行新的工程目标。\n'
                f'{failure_zh(fcls)}\n'
                f'限制类型：{cls["zh_name"]}（不是 AI 服务商额度，也不是真钱）。\n'
                f'项目：{project_id or "veltrix"}\n'
                f'系统会在席位释放后自动检查等待队列；查进度/查预算/审批/取消仍可用。\n'
            )
            if solution:
                body += f'\n说明：{solution}\n'
            body += '\n' + explain_zh(snap, project_id=project_id)
            return body
        except Exception:
            return (
                f'{failure_zh(fcls)}\n'
                f'项目「{project_id or "未知"}」内部并发席位可能已满。\n'
                f'{solution or ""}'
            )
    if fcls.get('failure_class') == 'permission_deny' or \
            code == '紧急停止/暂停中；先 /resume confirm' or '暂停' in code:
        if '暂停' in code or fcls.get('subclass') == 'emergency_stop':
            return '系统处于紧急停止/暂停，需先发送 `/resume confirm` 再继续。'
        return failure_zh(fcls) + (f'\n{solution}' if solution else '')
    if code == '目标太短' or fcls.get('failure_class') == 'understand_fail':
        return (
            failure_zh(fcls) + '\n'
            + (solution or '请补充想达成的结果（做什么、在哪个项目），或说明只是聊天。')
        )
    if fcls.get('failure_class') == 'capability_gap' or block == 'capability_gap':
        return (
            failure_zh(fcls) + '\n'
            + (solution or '现有能力尚不能直接覆盖；我可以说明缺口并建议下一步，但不会假装已执行。')
        )
    if block == 'clarify':
        return solution or failure_zh(fcls)
    return (
        f'{failure_zh(fcls)}\n'
        f'阻塞环节：{block or "unknown"}\n'
        f'{solution or "可换种说法、指定项目，或问「我能做什么」。"}'
    )
