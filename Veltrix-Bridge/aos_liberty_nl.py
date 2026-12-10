#!/usr/bin/env python3
"""VELTRIX LIBERTY · AI 语义意图（不依赖固定命令；正则仅作快路径/回退）。

优先 DeepSeek headless 短提示返回 JSON；失败则用扩展口语启发式 + 对话上下文。
"""
from __future__ import annotations

import hashlib
import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
CACHE = ROOT / 'aos' / 'liberty' / 'nl_cache'
LEXICON = {
    'VELTRIX': ['veltrix', '维特里克斯', '威特里克斯', '维尔特里克斯'],
    'MedCore': ['medcore', 'med core', '麦德科', '梅德科', '梅德core'],
    'Codex': ['codex', '扣打克斯', '扣得克斯', 'code x'],
    'Cursor': ['cursor', '光标', 'curser', 'cursr'],
    'DeepSeek': ['deepseek', 'deep seek', '深度求索', '迪普西克'],
    'Goal Engine': ['goal engine', '目标引擎'],
    'Nexus': ['nexus', '奈克萨斯', '夜莺'],
    'TITAN': ['titan', '泰坦', '黑豹'],
    'CORTEX': ['cortex', '皮层', '仿脑'],
    'SENTINEL': ['sentinel', '哨兵', '森蒂奈'],
    'OMNIVERSE': ['omnivers', 'omniverse', 'omni verse', '多元宇宙', '欧米维斯'],
    'PARADOX': ['paradox', '平行世界'],
    'VITALIS': ['vitalis', '生命态'],
    'LIBERTY': ['liberty', '自由层'],
}

INTENTS = (
    'help', 'progress', 'continue', 'handoff', 'ai_status', 'nodes', 'health',
    'pause', 'resume_auto', 'freedom', 'menu', 'report_depth', 'results',
    'projects', 'features', 'memory', 'suggestions', 'collab', 'explore',
    'sentinel', 'cortex', 'titan', 'approve', 'goal', 'clarify', 'notify_on_done',
    'vitalis', 'paradox', 'omniverse',
    # 开放语义扩展（快捷入口之外）
    'chat', 'knowledge', 'novel',
)


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def normalize_lexicon(text: str) -> str:
    t = text or ''
    for canon, alts in LEXICON.items():
        if canon in t or re.search(rf'\b{re.escape(canon)}\b', t, flags=re.I):
            continue
        for a in sorted(alts, key=len, reverse=True):
            if not a or a.lower() == canon.lower():
                continue
            if re.search(r'[a-zA-Z]', a):
                rx = re.compile(rf'(?<![a-zA-Z]){re.escape(a)}(?![a-zA-Z])', re.I)
            else:
                rx = re.compile(re.escape(a), re.I)
            if rx.search(t):
                t = rx.sub(canon, t)
                break
    return t


def detect_report_depth(text: str) -> str | None:
    t = text or ''
    if re.search(r'(简单说|一句话|只告诉我结果|极简)', t):
        return 'minimal'
    if re.search(r'(详细讲|完整技术|深度报告|给我完整)', t):
        return 'deep'
    if re.search(r'(战略|规划|能力缺口|未来)', t):
        return 'strategy'
    if re.search(r'(普通|日常)', t):
        return 'normal'
    return None


def _heuristic(text: str, ctx: str = '') -> dict:
    raw = (text or '').strip()
    t = normalize_lexicon(raw)
    low = t.lower()

    depth = detect_report_depth(t)
    # 「简单说 / 一句话总结」等单独出现即切换报告深度
    if depth and (
            re.search(r'(报告|汇报|讲讲|说说|进度|结果|总结|概况)', t)
            or re.search(r'^(简单说|详细讲讲|只告诉我结果|给我一句话|战略报告|深度报告)[。.!！]?$', t)
            or len(t) <= 16):
        return {'intent': 'report_depth', 'confidence': 0.9, 'depth': depth,
                'slots': {}, 'normalized': t}

    # 口语 / 模糊示例覆盖（中英）
    if re.search(
            r'(你们今天都干(啥|什么)了|干了啥|今天.*成果|汇报一下|推进到哪|瞅一眼.*推进|这阵子|'
            r'劳驾.*进度|顺不顺|'
            r'what are they doing|what.?s going on today|status today)', t, re.I):
        return {'intent': 'progress', 'confidence': 0.92, 'slots': {}, 'normalized': t}
    if re.search(r'(还有什么没做完|没做完|还剩什么|outstanding|what.?s left)', t, re.I):
        return {'intent': 'progress', 'confidence': 0.9, 'slots': {}, 'normalized': t}
    if re.search(
            r'(让他们继续|继续干|接着干|继续做|让.*继续|^好的?\s*继续|继续$|'
            r'刚才那个不行|换一种(方法)?|换个法子|让他们自己研究|'
            r'keep going|continue (the )?(work|task))', t, re.I):
        return {'intent': 'continue', 'confidence': 0.9, 'slots': {}, 'normalized': t}
    if re.search(
            r'(还有什么值得优化|值得优化|主动建议|系统建议|看看.*优化|'
            r'optimize (the )?workflow|worth optimizing|any suggestions)', t, re.I):
        return {'intent': 'suggestions', 'confidence': 0.9, 'slots': {}, 'normalized': t}
    if re.search(r'(你们三个商量|商量一下|最好的方案|一起讨论|联合给出)', t):
        return {'intent': 'collab', 'confidence': 0.9, 'slots': {'mode': 'best_plan'}, 'normalized': t}
    if re.search(r'(这个功能不是已经有了|是不是重复|别重复开发|已经有了吗|duplicate)', t, re.I):
        return {'intent': 'features', 'confidence': 0.9, 'slots': {'check_dupe': True}, 'normalized': t}
    if re.search(
            r'(把整个架构重新优化|重新优化.*架构|架构改造|'
            r'fix (the )?architecture|re[- ]?architect|optimize (the )?architecture)', t, re.I):
        return {'intent': 'titan', 'confidence': 0.88, 'slots': {}, 'normalized': t}
    if re.search(r'(完成以后告诉我|做完告诉我|完成后通知|notify (me )?when (done|finished))', t, re.I):
        return {'intent': 'notify_on_done', 'confidence': 0.9, 'slots': {}, 'normalized': t}
    if re.search(r'(菜单|工作台|打开菜单|可视化|\bmenu\b|\bworkbench\b)', t, re.I):
        return {'intent': 'menu', 'confidence': 0.95, 'slots': {}, 'normalized': t}
    if re.search(r'(自由度|自主等级|切换.*f[0-5]|\bf[0-5]\b|switch to f[0-5])', t, re.I):
        return {'intent': 'freedom', 'confidence': 0.92, 'slots': {}, 'normalized': t}
    if re.search(r'(恢复自主|继续自主|resume (auto|autonomous))', t, re.I):
        return {'intent': 'resume_auto', 'confidence': 0.9, 'slots': {}, 'normalized': t}
    if re.search(r'(暂停全部|全部暂停|紧急停止|pause\s*all|stop\s*all\s*auto)', t, re.I):
        return {'intent': 'pause', 'confidence': 0.93, 'slots': {}, 'normalized': t}
    if re.search(r'(探索|研究新技术|隔离实验|主动研究)', t):
        return {'intent': 'explore', 'confidence': 0.85, 'slots': {}, 'normalized': t}
    if re.search(
            r'(整个系统状态|生命状态|经络|气血循环|vitalis|'
            r'今天.*创造了什么|有没有什么地方堵住|自己商量下一步|'
            r'跑一轮生命|生命循环)', t, re.I):
        return {'intent': 'vitalis', 'confidence': 0.93, 'slots': {}, 'normalized': t}
    if re.search(
            r'(平行世界|创造.*三个.*世界|实验世界|梦境模式|反事实|'
            r'挑战.*架构|融合.*世界|关闭所有实验世界|paradox|'
            r'回到以前的版本|另一条路线)', t, re.I):
        return {'intent': 'paradox', 'confidence': 0.93, 'slots': {}, 'normalized': t}
    if re.search(
            r'(多元宇宙|omniverse|omnivers|数字生态|能力图谱|宇宙状态|'
            r'注册.?iphone|注册.?ipad|打开应用|跨宇宙|'
            r'无线连接|连接\s*iPad|连接\s*iPhone|iPad\s*连接|网关)', t, re.I):
        return {'intent': 'omniverse', 'confidence': 0.93, 'slots': {}, 'normalized': t}
    if re.search(
            r'((cursor|codex|deepseek).*(干(什么|啥)|在做什么|状态)|'
            r'(谁在工作|哪个ai|智能体状态|ai\s*状态))', t, re.I):
        return {'intent': 'ai_status', 'confidence': 0.9, 'slots': {}, 'normalized': t}
    if re.search(
            r'(让\s*(codex|cursor|deepseek).*(接手|接管)|take over|handoff|'
            r'(codex|cursor|deepseek).*(接手|接管|take over))', t, re.I):
        return {'intent': 'handoff', 'confidence': 0.9, 'slots': {}, 'normalized': t}
    if re.search(
            r'(待审批|有哪些待审批|批准|拒绝|暂缓|'
            r'pending approvals?|show (pending )?approvals?)', t, re.I):
        return {'intent': 'approve', 'confidence': 0.9, 'slots': {}, 'normalized': t}

    # 复用原有规则意图名（与 aos_nexus.INTENT_RULES 对齐）
    try:
        from aos_nexus import INTENT_RULES
        for name, rx in INTENT_RULES:
            if rx.search(t):
                return {'intent': name, 'confidence': 0.86, 'slots': {}, 'normalized': t,
                        'via': 'legacy_rule'}
    except Exception:
        pass

    # 含明确开发动词 → goal
    if re.search(r'(开发|实现|修复|优化|重构|写一个|帮我做|排查|看一下.*(日志|质量))', t):
        return {'intent': 'goal', 'confidence': 0.75, 'slots': {}, 'normalized': t}

    # 上下文续话：很短且有焦点；无上下文的纯应答 → 澄清而非硬猜
    if len(t) <= 12 and re.search(r'^(好的|可以|行|继续|同意|就这样|嗯)[。.!！]?$', t):
        if ctx:
            return {'intent': 'continue', 'confidence': 0.7, 'slots': {'ack': True}, 'normalized': t}
        return {'intent': 'clarify', 'confidence': 0.55, 'slots': {}, 'normalized': t,
                'clarify': '好的——请补充要继续哪一项，或说「进度」查看当前任务。'}

    if len(t) < 4:
        return {'intent': 'clarify', 'confidence': 0.5, 'slots': {}, 'normalized': t,
                'clarify': '请再说具体一点，例如想查进度、交接任务，还是下达新目标？'}

    return {'intent': 'goal', 'confidence': 0.55, 'slots': {}, 'normalized': t, 'via': 'default_goal'}


def _cache_get(key: str) -> dict | None:
    p = CACHE / f'{key}.json'
    if not p.is_file():
        return None
    try:
        obj = json.loads(p.read_text(encoding='utf-8'))
        # 1h ttl
        return obj.get('result')
    except (OSError, ValueError):
        return None


def _cache_put(key: str, result: dict) -> None:
    CACHE.mkdir(parents=True, exist_ok=True, mode=0o700)
    p = CACHE / f'{key}.json'
    p.write_text(json.dumps({'at': now(), 'result': result}, ensure_ascii=False, indent=2) + '\n',
                 encoding='utf-8')
    try:
        p.chmod(0o600)
    except OSError:
        pass


def _ai_classify(text: str, ctx: str) -> dict | None:
    """DeepSeek 短提示 JSON；失败返回 None（不假装成功）。"""
    try:
        import ai_hub
        if not ai_hub.ADAPTERS_BY_ID['deepseek'].automatic_ready():
            return None
    except Exception:
        return None

    key = hashlib.sha256((text + '|' + ctx[-500:]).encode()).hexdigest()[:16]
    cached = _cache_get(key)
    if cached:
        cached = dict(cached)
        cached['via'] = 'ai_cache'
        return cached

    prompt = (
        '你是 VELTRIX 意图分类器。只输出一行 JSON，不要解释。\n'
        f'可选 intent：{",".join(INTENTS)}\n'
        '字段：intent, confidence(0-1), slots(object), clarify(string|null)\n'
        '理解中英口语、错别字、指代。实质性歧义才填 clarify。\n'
        f'<context>\n{ctx[-1200:]}\n</context>\n'
        f'<utterance>\n{text}\n</utterance>'
    )
    try:
        task = ai_hub.new_adapter_task(
            'deepseek', prompt, [], mode='read-only', timeout=45, project='liberty-nl')
        ai_hub.run_deepseek_headless(task)
        out = (task.get('output') or '')
        # 取最后一个 {..}
        m = re.search(r'\{[^{}]+\}', out[out.rfind('{'):] if '{' in out else '')
        if not m:
            m = re.search(r'\{.*\}', out, re.S)
        if not m:
            return None
        data = json.loads(m.group(0))
        intent = data.get('intent') or 'goal'
        if intent not in INTENTS:
            intent = 'goal'
        result = {
            'intent': intent,
            'confidence': float(data.get('confidence') or 0.7),
            'slots': data.get('slots') or {},
            'clarify': data.get('clarify'),
            'normalized': normalize_lexicon(text),
            'via': 'deepseek',
        }
        _cache_put(key, result)
        return result
    except Exception:
        return None


def classify(text: str, *, chat_id: str | int | None = None,
             prefer_ai: bool = True, voice: bool = False) -> dict:
    raw = (text or '').strip()
    if not raw:
        return {'intent': 'clarify', 'confidence': 0, 'slots': {},
                'clarify': '请告诉我你想做什么。'}
    if raw.startswith('/'):
        return {'intent': 'slash', 'confidence': 1.0, 'slots': {}, 'normalized': raw}

    # 开放语义中枢：纠错 + 言语行为（正则/白名单仅作快路径，不作能力上限）
    semantic = None
    try:
        from aos_liberty_semantic import understand, repair_voice_text
        repair = repair_voice_text(raw)
        if repair.get('changed'):
            raw = repair['repaired']
        semantic = understand(raw, chat_id=chat_id, voice=voice, prefer_ai=prefer_ai)
        raw = semantic.get('utterance') or raw
    except Exception:
        semantic = None

    ctx = ''
    dialog_turns = 0
    if chat_id is not None:
        try:
            from aos_liberty_dialog import context_blob, resolve_followup_refs, load as load_dialog
            ctx = context_blob(chat_id)
            dialog_turns = len((load_dialog(chat_id).get('turns') or []))
            raw = resolve_followup_refs(raw, chat_id)
        except Exception:
            pass

    depth = detect_report_depth(raw)
    if chat_id is not None and depth:
        try:
            from aos_liberty_dialog import set_report_depth
            set_report_depth(chat_id, depth)
        except Exception:
            pass

    # 仅当确有历史轮次时，把上下文交给启发式（避免「报告深度」行冒充对话）
    h_ctx = ctx if dialog_turns > 0 else ''
    h = _heuristic(raw, h_ctx)
    # new_task 与 goal 同属目标引擎入口
    if h.get('intent') == 'new_task':
        h = dict(h)
        h['intent'] = 'goal'

    ai = _ai_classify(raw, ctx) if prefer_ai else None
    if ai and ai.get('intent') == 'new_task':
        ai = dict(ai)
        ai['intent'] = 'goal'
    if ai and ai.get('clarify') and ai.get('confidence', 0) < 0.65:
        ai = dict(ai)
        ai['intent'] = 'clarify'

    # 快路径：强启发式非 goal（菜单/进度/模块）仍优先
    if h.get('confidence', 0) >= 0.85 and h.get('intent') not in ('goal', 'clarify', 'novel'):
        out = dict(h)
        if semantic:
            out['speech_act'] = semantic.get('speech_act')
            out['semantic'] = {k: semantic.get(k) for k in (
                'speech_act', 'via', 'project_hint', 'repair') if k in semantic}
        return out

    # 开放语义：novel/chat/knowledge/compound 等不得被「默认 goal」吞掉而不解释
    if semantic and semantic.get('speech_act') in ('chat', 'knowledge', 'clarify'):
        return {
            'intent': semantic.get('route_intent') or semantic['speech_act'],
            'confidence': semantic.get('confidence') or 0.7,
            'slots': semantic.get('slots') or {},
            'normalized': raw,
            'clarify': semantic.get('clarify'),
            'speech_act': semantic.get('speech_act'),
            'semantic': semantic,
            'via': 'semantic_hub',
        }

    if ai and ai.get('confidence', 0) >= 0.55:
        if h.get('confidence', 0) > ai.get('confidence', 0) and h.get('intent') not in ('goal', 'clarify'):
            out = dict(h)
        elif ai.get('intent') == 'goal' and h.get('intent') not in ('goal', 'clarify') and h.get('confidence', 0) >= 0.7:
            out = dict(h)
        else:
            out = dict(ai)
    else:
        out = dict(h) if h else {'intent': 'goal', 'confidence': 0.5, 'slots': {}, 'normalized': raw}

    # 语义中枢覆盖 route：未知任务标 novel，仍可进入 goal 但附带动态方案
    if semantic:
        out['speech_act'] = semantic.get('speech_act')
        out['semantic'] = semantic
        out['project_hint'] = semantic.get('project_hint')
        if semantic.get('speech_act') == 'novel' and out.get('intent') == 'goal':
            out['via'] = 'semantic_novel'
            out['slots'] = {**(out.get('slots') or {}), 'open_ended': True,
                            **(semantic.get('slots') or {})}
        elif semantic.get('route_intent') and out.get('intent') in ('goal', 'clarify') and \
                semantic.get('confidence', 0) >= 0.75 and \
                semantic.get('route_intent') not in ('goal', 'clarify'):
            out['intent'] = semantic['route_intent']
            out['via'] = 'semantic_route'
            out['confidence'] = max(out.get('confidence') or 0, semantic.get('confidence') or 0)
    return out
