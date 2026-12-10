#!/usr/bin/env python3
"""VELTRIX LIBERTY · Telegram 可视化菜单（InlineKeyboard）。"""
from __future__ import annotations


def main_menu() -> dict:
    return {
        'inline_keyboard': [
            [
                {'text': '📁 项目', 'callback_data': 'lb:menu:projects'},
                {'text': '🤖 三个 AI', 'callback_data': 'lb:menu:ais'},
            ],
            [
                {'text': '🖥 八节点', 'callback_data': 'lb:menu:nodes'},
                {'text': '🛠 当前任务', 'callback_data': 'lb:menu:tasks'},
            ],
            [
                {'text': '✨ 最新成果', 'callback_data': 'lb:menu:results'},
                {'text': '💡 系统建议', 'callback_data': 'lb:menu:suggest'},
            ],
            [
                {'text': '🔐 待审批', 'callback_data': 'lb:menu:approvals'},
                {'text': '🎚 自主模式', 'callback_data': 'lb:menu:freedom'},
            ],
            [
                {'text': '⏱ 报告频率', 'callback_data': 'lb:menu:report'},
                {'text': '⏸ 暂停全部', 'callback_data': 'lb:menu:pause'},
            ],
            [
                {'text': '📊 今日概况', 'callback_data': 'lb:menu:overview'},
                {'text': '🫀 生命状态', 'callback_data': 'lb:menu:vitalis'},
            ],
            [
                {'text': '🌀 平行世界', 'callback_data': 'lb:menu:paradox'},
                {'text': '🌌 多元宇宙', 'callback_data': 'lb:menu:omniverse'},
            ],
            [
                {'text': '📦 待交接', 'callback_data': 'ho:list:'},
                {'text': '📡 节点探测', 'callback_data': 'np:list:'},
                {'text': '📱 设备网关', 'callback_data': 'omni:gateway'},
            ],
        ]
    }


def freedom_menu() -> dict:
    return {
        'inline_keyboard': [
            [
                {'text': 'F0 待命', 'callback_data': 'lb:f:F0'},
                {'text': 'F1 建议', 'callback_data': 'lb:f:F1'},
                {'text': 'F2 维护', 'callback_data': 'lb:f:F2'},
            ],
            [
                {'text': 'F3 研发', 'callback_data': 'lb:f:F3'},
                {'text': 'F4 协作', 'callback_data': 'lb:f:F4'},
                {'text': 'F5 全域', 'callback_data': 'lb:f:F5'},
            ],
            [{'text': '« 返回', 'callback_data': 'lb:menu:home'}],
        ]
    }


def report_menu() -> dict:
    return {
        'inline_keyboard': [
            [
                {'text': '极简', 'callback_data': 'lb:depth:minimal'},
                {'text': '普通', 'callback_data': 'lb:depth:normal'},
            ],
            [
                {'text': '深度', 'callback_data': 'lb:depth:deep'},
                {'text': '战略', 'callback_data': 'lb:depth:strategy'},
            ],
            [{'text': '« 返回', 'callback_data': 'lb:menu:home'}],
        ]
    }


def parse_callback(data: str) -> dict | None:
    raw = (data or '').strip()
    if not raw.startswith('lb:'):
        return None
    parts = raw.split(':')
    if len(parts) < 3:
        return None
    return {'ns': parts[0], 'kind': parts[1], 'value': parts[2]}


def handle_callback(parsed: dict, *, chat_id: str | int) -> dict:
    kind = parsed.get('kind')
    value = parsed.get('value')
    if kind == 'menu':
        if value == 'home':
            return {'ok': True, 'reply': 'VELTRIX 指挥菜单', 'markup': main_menu()}
        if value == 'overview':
            from aos_liberty_report import render
            from aos_liberty_dialog import load
            depth = (load(chat_id).get('report_depth') or 'normal')
            r = render(depth)
            return {'ok': True, 'reply': r['reply'], 'markup': main_menu()}
        if value == 'projects':
            from aos_nexus import handle_nl
            r = handle_nl('有哪些项目', source='liberty_menu')
            return {'ok': True, 'reply': r.get('reply') or '暂无项目', 'markup': main_menu()}
        if value == 'ais':
            from aos_nexus import handle_nl
            r = handle_nl('谁在工作', source='liberty_menu')
            return {'ok': True, 'reply': r.get('reply') or 'AI 状态暂不可用', 'markup': main_menu()}
        if value == 'nodes':
            from aos_nexus import handle_nl
            r = handle_nl('八个节点', source='liberty_menu')
            return {'ok': True, 'reply': r.get('reply') or '节点暂不可用', 'markup': main_menu()}
        if value == 'tasks':
            from aos_liberty_report import render
            r = render('normal')
            return {'ok': True, 'reply': r['reply'], 'markup': main_menu()}
        if value == 'results':
            from aos_nexus import handle_nl
            r = handle_nl('最新成果', source='liberty_menu')
            return {'ok': True, 'reply': r.get('reply') or '暂无成果摘要', 'markup': main_menu()}
        if value == 'suggest':
            from aos_nexus import handle_nl
            r = handle_nl('看看还有什么值得优化的', source='liberty_menu')
            return {'ok': True, 'reply': r.get('reply') or '暂无建议', 'markup': main_menu()}
        if value == 'approvals':
            import aos_approval
            return {'ok': True, 'reply': aos_approval.pending_summary_text('prod'), 'markup': main_menu()}
        if value == 'freedom':
            from aos_liberty_freedom import summary_zh
            return {'ok': True, 'reply': summary_zh(), 'markup': freedom_menu()}
        if value == 'report':
            try:
                from aos_liberty_schedule import summary_zh
                hint = summary_zh()
            except Exception:
                hint = '可用自然语言改时刻，例如「晨报改成九点」。'
            return {
                'ok': True,
                'reply': '选择报告深度（下方按钮）。\n\n' + hint,
                'markup': report_menu(),
            }
        if value == 'pause':
            from aos_liberty_freedom import pause_all
            r = pause_all(by=f'tg:{chat_id}')
            return {'ok': True, 'reply': r.get('reply'), 'markup': main_menu()}
        if value == 'vitalis':
            import aos_vitalis
            r = aos_vitalis.report(depth='normal')
            return {'ok': True, 'reply': r.get('reply') or 'VITALIS 暂不可用', 'markup': main_menu()}
        if value == 'paradox':
            from aos_paradox_report import render
            r = render()
            return {'ok': True, 'reply': r.get('reply') or 'PARADOX 暂不可用', 'markup': main_menu()}
        if value == 'omniverse':
            import aos_omniverse
            r = aos_omniverse.report()
            return {'ok': True, 'reply': r.get('reply') or 'OMNIVERSE 暂不可用', 'markup': main_menu()}
    if kind == 'f':
        from aos_liberty_freedom import set_level, summary_zh
        r = set_level(value, by=f'tg:{chat_id}')
        if not r.get('ok'):
            return {'ok': False, 'reply': r.get('error') or '切换失败'}
        return {'ok': True, 'reply': summary_zh(), 'markup': main_menu()}
    if kind == 'depth':
        from aos_liberty_dialog import set_report_depth
        from aos_liberty_report import render
        set_report_depth(chat_id, value)
        r = render(value)
        return {'ok': True, 'reply': f'已切换为「{value}」报告\n\n' + r['reply'], 'markup': main_menu()}
    return {'ok': False, 'reply': '未知菜单操作'}
