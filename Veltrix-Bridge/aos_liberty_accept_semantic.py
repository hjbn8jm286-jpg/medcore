#!/usr/bin/env python3
"""开放语义专项验收：≥200 条表达；理解≠执行；独立 holdout 集。

不得把测试句硬编码进启发式来刷分；holdout 只出现在本文件。
"""
from __future__ import annotations

import json
import random
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'liberty' / f"SEMANTIC-ACCEPT-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
BRIDGE = Path(__file__).resolve().parent


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


# —— 训练/回归可见集（可与启发式重叠）——
SEEN = [
    # 常规中文
    ('进度怎么样', 'progress'),
    ('今天干了啥', 'progress'),
    ('打开菜单', 'menu'),
    ('切换到 F3', 'freedom'),
    ('你们三个商量一下', 'collab'),
    ('还有什么值得优化', 'suggestions'),
    ('暂停全部自动任务', 'pause'),
    ('恢复自主', 'resume_auto'),
    # 口语
    ('接着干', 'continue'),
    ('好的继续', 'continue'),
    ('让他们自己研究', 'continue'),
    ('刚才那个不行换一种方法', 'continue'),
    # 中英混合
    ('MedCore status 怎么样', 'progress'),
    ('open app Safari', 'omniverse'),
    ('OMNIVERSE 宇宙状态', 'omniverse'),
    ('run vitalis report', 'vitalis'),
    # 模块
    ('平行世界状态', 'paradox'),
    ('生命状态怎么样', 'vitalis'),
    ('哨兵早报', 'sentinel'),
    # 闲聊/知识
    ('你好', 'chat'),
    ('什么是 OMNIVERSE', 'knowledge'),
    # 工程
    ('帮我修复登录超时 bug', 'goal'),
    ('重构鉴权中间件', 'goal'),
]

# —— Holdout：刻意陌生表达，禁止为刷分写入 _heuristic ——
HOLDOUT = [
    '劳驾瞅一眼这阵子推进到哪了呗',
    '那个啥 继续刚才聊的',
    '把 Finder 给我拉起来',
    'Safari 开一下呗谢谢',
    'omnivers 现在整得怎么样了',
    'o m n i v e r s e 状态',
    '扣打克斯接手光标没做完的',
    '深度求索帮我瞅瞅日志',
    '别整固定口令了 你听人话行不行',
    '我想让电脑自己把备忘录打开',
    '战略上咱们还缺啥能力',
    '这个需求系统压根没预设过：把三份周报合成一页摘要发我',
    '一边查进度一边打开 TextEdit',
    '跨设备：iPad 上看到的任务同步到 Mac',
    '网站那边帮我查一下公开文档里 gateway 怎么配',
    '换个法子做 刚才路线不通',
    '任务接管给 cursor 接着啃',
    '模糊一点：弄好就行别问我细节太多',
    '复合目标：先看 vitalis 再开一个 paradox 实验世界',
    '英中混着说 continue the MedCore work 然后 report',
]


def _expand_to_200() -> list[tuple[str, str | None, str]]:
    """生成 ≥200 条：seen + holdout + 模板扩展。返回 (text, expect_intent|None, bucket)."""
    items: list[tuple[str, str | None, str]] = []
    for t, exp in SEEN:
        items.append((t, exp, 'seen'))
    for t in HOLDOUT:
        items.append((t, None, 'holdout'))

    templates = [
        ('查一下{p}进度', 'progress', 'seen'),
        ('{p}现在怎么样了', 'progress', 'seen'),
        ('帮我打开应用 {a}', 'omniverse', 'seen'),
        ('用电脑打开 {a}', 'omniverse', 'seen'),
        ('让 {ai} 接手后续', 'handoff', 'seen'),
        ('请 {ai} take over', 'handoff', 'seen'),
        ('详细讲讲系统状态', 'report_depth', 'seen'),
        ('简单说结果', 'report_depth', 'seen'),
        ('开展隔离实验：{topic}', 'explore', 'seen'),
        ('研究新技术 {topic}', 'explore', 'seen'),
        ('修复 {topic} 的缺陷', 'goal', 'seen'),
        ('实现一个 {topic} 小功能', 'goal', 'seen'),
        # holdout-ish paraphrases（不绑定 expect，避免刷分）
        ('麻烦瞅瞅 {p} 那边顺不顺', None, 'holdout'),
        ('把 {a} 弄出来给我用用', None, 'holdout'),
        ('{ai} 接着啃 {topic}', None, 'holdout'),
        ('没预设过的活：整理 {topic} 并告诉我结论', None, 'holdout'),
    ]
    projects = ['MedCore', 'VELTRIX', 'veltrix-aos', 'OMNIVERSE']
    apps = ['Safari', 'Finder', 'TextEdit', 'Notes', 'Terminal']
    ais = ['Codex', 'Cursor', 'DeepSeek']
    topics = [
        '网关心跳', '语音纠错', '预算门禁', '共享任务', '并行世界隔离',
        '本地网络权限', '意图路由', '能力注册表', '交接包清理', '中英混合指令',
    ]

    rng = random.Random(20261129)
    while len(items) < 220:
        tmpl, exp, bucket = templates[len(items) % len(templates)]
        text = tmpl.format(
            p=rng.choice(projects),
            a=rng.choice(apps),
            ai=rng.choice(ais),
            topic=rng.choice(topics),
        )
        # 轻微口语扰动（holdout 扰动更大）
        if bucket == 'holdout' or rng.random() < 0.35:
            noise = rng.choice(['呗', '谢谢', '劳驾', '麻烦', '哈', ''])
            if noise:
                text = text + noise
            bucket = 'holdout' if exp is None else bucket
        items.append((text, exp, bucket))
    return items[:220]


def _classify(text: str) -> dict:
    from aos_liberty_nl import classify
    return classify(text, chat_id='semantic-accept', prefer_ai=False)


def _route_dry(text: str, cls: dict) -> dict:
    """路由层干跑：不强制真实执行成功；记录是否进入合理通道。"""
    intent = cls.get('intent')
    speech = cls.get('speech_act')
    ok_route = intent not in (None, '')
    # 理解成功标准：有言语行为或非空意图
    understood = bool(speech or intent)
    # 执行通道：chat/knowledge/clarify 不算 goal 执行；其余算 routed
    exec_channel = intent not in ('clarify',)
    return {
        'understood': understood,
        'intent': intent,
        'speech_act': speech,
        'routed': ok_route,
        'exec_channel': exec_channel,
        'via': cls.get('via'),
    }


def main():
    import sys
    sys.path.insert(0, str(BRIDGE))
    items = _expand_to_200()
    rows = []
    stats = {
        'n': 0,
        'stt_repair_ok': 0,  # 词表纠错样例
        'intent_match_seen': 0,
        'intent_seen_n': 0,
        'understood': 0,
        'routed': 0,
        'holdout_understood': 0,
        'holdout_n': 0,
        'not_hard_reject': 0,
    }

    # 语音纠错专项
    from aos_liberty_semantic import repair_voice_text
    voice_cases = [
        ('omnivers 状态', 'OMNIVERSE'),
        ('o m n i v e r s e', 'omniverse'),
        ('扣打克斯接手', 'Codex'),
        ('curser 进度', 'Cursor'),
    ]
    voice_ok = 0
    for raw, needle in voice_cases:
        r = repair_voice_text(raw)
        if needle.lower() in (r.get('repaired') or '').lower() or needle in (r.get('repaired') or ''):
            voice_ok += 1
    stats['stt_repair_ok'] = voice_ok
    stats['stt_repair_n'] = len(voice_cases)

    for text, expect, bucket in items:
        cls = _classify(text)
        route = _route_dry(text, cls)
        hit = None
        if expect:
            stats['intent_seen_n'] += 1
            hit = (cls.get('intent') == expect) or (
                expect == 'goal' and cls.get('intent') in ('goal', 'novel', 'titan'))
            if expect == 'omniverse' and cls.get('intent') == 'omniverse':
                hit = True
            if hit:
                stats['intent_match_seen'] += 1
        if bucket == 'holdout':
            stats['holdout_n'] += 1
            if route['understood']:
                stats['holdout_understood'] += 1
        if route['understood']:
            stats['understood'] += 1
        if route['routed']:
            stats['routed'] += 1
        # 不得因陌生表达直接空拒绝
        if cls.get('intent') not in (None, '') and cls.get('intent') != 'empty':
            stats['not_hard_reject'] += 1
        stats['n'] += 1
        rows.append({
            'text': text, 'bucket': bucket, 'expect': expect,
            'intent': cls.get('intent'), 'speech_act': cls.get('speech_act'),
            'via': cls.get('via'), 'confidence': cls.get('confidence'),
            'expect_hit': hit, **route,
        })

    # 抽样真实 handle_nl（不计入刷分；验证执行通道可调用）
    from aos_nexus import handle_nl
    smoke = []
    for text in ['你好', '进度怎么样', '什么是 OMNIVERSE', '劳驾瞅一眼这阵子推进到哪了呗']:
        r = handle_nl(text, source='semantic-accept', chat_id='semantic-accept')
        smoke.append({
            'text': text, 'ok': r.get('ok'), 'intent': r.get('intent'),
            'speech_act': r.get('speech_act'),
            'reply_head': (r.get('reply') or '')[:120],
            'has_trace_or_plan': bool(r.get('unknown_plan') or r.get('error_code')),
        })

    # MATRIX 基线只读核验
    matrix_ok = False
    try:
        import aos_omniverse
        inv = aos_omniverse.inventory()
        m = (inv.get('modules') or {}).get('MATRIX') or {}
        matrix_ok = m.get('pass_complete') == 110
    except Exception:
        matrix_ok = False

    report = {
        'schema': 'veltrix.liberty.semantic_accept/v1',
        'at': now(),
        'n_expressions': stats['n'],
        'rates': {
            'voice_repair': voice_ok / max(1, len(voice_cases)),
            'intent_accuracy_seen': stats['intent_match_seen'] / max(1, stats['intent_seen_n']),
            'understand_rate': stats['understood'] / max(1, stats['n']),
            'route_rate': stats['routed'] / max(1, stats['n']),
            'holdout_understand_rate': stats['holdout_understood'] / max(1, stats['holdout_n']),
            'no_hard_reject_rate': stats['not_hard_reject'] / max(1, stats['n']),
        },
        'stats': stats,
        'smoke_nl': smoke,
        'matrix_110_intact': matrix_ok,
        'note': '理解成功≠执行成功；holdout 未写入启发式；预算失败须走分类错误码',
        'rows_sample': rows[:40],
        'rows_path_hint': 'full rows embedded below when n<=300',
        'rows': rows,
    }
    # 门槛：200+、seen 意图准确率≥0.7、holdout 理解≥0.85、无硬拒绝≥0.95、MATRIX 完好
    gates = {
        'n_ge_200': stats['n'] >= 200,
        'seen_intent_ge_0_70': report['rates']['intent_accuracy_seen'] >= 0.70,
        'holdout_ge_0_85': report['rates']['holdout_understand_rate'] >= 0.85,
        'no_reject_ge_0_95': report['rates']['no_hard_reject_rate'] >= 0.95,
        'matrix_110': matrix_ok,
        'voice_repair_ge_0_75': report['rates']['voice_repair'] >= 0.75,
    }
    report['gates'] = gates
    report['passed'] = all(gates.values())

    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2, default=str) + '\n', encoding='utf-8')
    print('SEMANTIC_ACCEPT', OUT)
    print('n=', stats['n'], 'passed=', report['passed'])
    for k, v in gates.items():
        print(('PASS' if v else 'FAIL'), k)
    for k, v in report['rates'].items():
        print(f'  {k}={v:.3f}')
    return report


if __name__ == '__main__':
    rep = main()
    raise SystemExit(0 if rep.get('passed') else 1)
