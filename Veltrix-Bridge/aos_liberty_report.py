#!/usr/bin/env python3
"""VELTRIX LIBERTY · 面向用户的中文分层报告（真实数据，不虚构）。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'


def now_local_zh() -> str:
    # 默认 Asia/Shanghai 展示
    try:
        from zoneinfo import ZoneInfo
        return datetime.now(ZoneInfo('Asia/Shanghai')).strftime('%Y-%m-%d %H:%M')
    except Exception:
        return datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M UTC')


def _safe_json(path: Path) -> dict:
    if not path.is_file():
        return {}
    try:
        return json.loads(path.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return {}


def _ai_busy() -> list[str]:
    lines = []
    try:
        from aos_nexus_bus import offline_pending
        for a, name in (('cursor', 'Cursor'), ('codex', 'Codex'), ('deepseek', 'DeepSeek')):
            n = offline_pending(a).get('pending', 0)
            if n:
                lines.append(f'{name} 待读消息 {n} 条')
    except Exception:
        pass
    return lines


def _project_snapshot(pid: str = 'veltrix-aos') -> dict:
    try:
        from aos_nexus_state import get
        return get(pid) or {}
    except Exception:
        return {}


def _pending_approvals() -> int:
    try:
        import aos_approval
        return int(aos_approval.list_pending(channel='prod', limit=20).get('n') or 0)
    except Exception:
        return 0


def _matrix_pass() -> str:
    p = ROOT / 'aos' / 'receipts' / 'matrix' / 'MATRIX-REPORT.json'
    rep = _safe_json(p)
    c = rep.get('counts') or {}
    if c.get('pass_complete') is not None:
        return f"互联验收 {c.get('pass_complete')}/{c.get('paths_total') or 110}"
    return '互联验收状态暂不可读'


def _freedom_line() -> str:
    try:
        from aos_liberty_freedom import summary_zh, get_level
        return f'自主等级 {get_level()}'
    except Exception:
        return '自主等级未知'


def gather_facts() -> dict:
    st = _project_snapshot()
    active = st.get('tasks_active') or []
    open_t = st.get('tasks_open') or []
    return {
        'at_zh': now_local_zh(),
        'project': st.get('project_id') or 'veltrix-aos',
        'version': st.get('version'),
        'branch': st.get('branch'),
        'active_n': len(active),
        'open_n': len(open_t),
        'active': active[:5],
        'open': open_t[:5],
        'test_status': st.get('test_status'),
        'ai_busy': _ai_busy(),
        'pending_approvals': _pending_approvals(),
        'matrix': _matrix_pass(),
        'freedom': _freedom_line(),
        'owner': st.get('owner'),
    }


def render(depth: str = 'normal', *, detail: bool = False) -> dict:
    f = gather_facts()
    depth = depth if depth in ('minimal', 'normal', 'deep', 'strategy') else 'normal'

    one = (
        f"{f['at_zh']}：{f['matrix']}；进行中任务 {f['active_n']} 项；"
        f"待审批 {f['pending_approvals']}；{f['freedom']}。"
    )

    done = []
    if f['matrix']:
        done.append(f"已记录：{f['matrix']}（来自真实验收报告，非临场编造）。")
    if f.get('test_status'):
        done.append(f"测试状态：{f['test_status']}")

    doing = []
    for t in f['active']:
        if isinstance(t, dict):
            doing.append(f"{t.get('title') or t.get('id') or t}")
        else:
            doing.append(str(t))
    for line in f['ai_busy']:
        doing.append(line)
    if not doing:
        doing.append('当前无登记为「进行中」的任务（以共享状态为准）。')

    blocked = []
    for t in f['open']:
        if isinstance(t, dict):
            blocked.append(f"{t.get('title') or t.get('id') or t}")
        else:
            blocked.append(str(t))
    if f['pending_approvals']:
        blocked.append(f"有 {f['pending_approvals']} 项待你审批。")
    if not blocked:
        blocked.append('未发现登记中的阻塞项。')

    suggestions = []
    try:
        from aos_liberty_freedom import caps
        c = caps()
        if c.get('auto_discover'):
            suggestions.append('可让系统在授权范围内继续发现可优化点（说「看看还有什么值得优化的」）。')
        if c.get('level') in ('F4', 'F5'):
            suggestions.append('可让三个 AI 商量方案（说「你们三个商量一下，给我最好的方案」）。')
    except Exception:
        pass
    if f['pending_approvals']:
        suggestions.append('优先处理待审批事项（说「有哪些待审批」或点消息按钮）。')
    if not suggestions:
        suggestions.append('暂无额外建议。')

    next_actions = [
        '继续推进进行中任务' if f['active_n'] else '可下达新目标或查看建议',
        '需要时切换报告深度：简单说 / 详细讲讲 / 战略报告',
    ]
    decisions = []
    if f['pending_approvals']:
        decisions.append('审批待办事项（批准 / 拒绝 / 暂缓）')
    if not decisions:
        decisions.append('当前无必须立即决定的事项。')

    if depth == 'minimal':
        text = one
    elif depth == 'strategy':
        text = '\n'.join([
            '【战略报告】',
            '1. 一句话总结', one,
            '2. 已完成/已验证', *['· ' + x for x in done],
            '3. 进行中', *['· ' + x for x in doing],
            '4. 未解决问题', *['· ' + x for x in blocked],
            '5. 主动建议', *['· ' + x for x in suggestions],
            '6. 下一步', *['· ' + x for x in next_actions],
            '7. 需要你决定', *['· ' + x for x in decisions],
            '',
            f"自由度与边界：{f['freedom']}；高风险仍须单次审批。",
        ])
    elif depth == 'deep':
        text = '\n'.join([
            '【深度报告】',
            '1. 一句话总结', one,
            '2. 实际完成的工作', *['· ' + x for x in done],
            '3. 当前正在进行', *['· ' + x for x in doing],
            '4. 尚未解决', *['· ' + x for x in blocked],
            '5. 系统建议', *['· ' + x for x in suggestions],
            '6. 下一步', *['· ' + x for x in next_actions],
            '7. 需要你决定', *['· ' + x for x in decisions],
        ])
        if detail:
            text += '\n\n—— 技术详情 ——\n'
            text += json.dumps({
                'project': f['project'], 'branch': f['branch'], 'version': f['version'],
                'owner': f['owner'], 'active_raw': f['active'], 'open_raw': f['open'],
            }, ensure_ascii=False, indent=2)[:2500]
    else:  # normal
        text = '\n'.join([
            '【今日概况】',
            one,
            '',
            '正在做：',
            *['· ' + x for x in doing[:5]],
            '',
            '待关注：',
            *['· ' + x for x in blocked[:5]],
            '',
            '建议：',
            *['· ' + x for x in suggestions[:3]],
        ])

    return {
        'ok': True,
        'depth': depth,
        'reply': text,
        'facts': {k: f[k] for k in f if k not in ('active', 'open')},
        'at': now_local_zh(),
    }


def humanize_result(action: str, result: dict) -> str:
    """把内部 result 转成可读中文（供 Telegram format_result 使用）。"""
    if not isinstance(result, dict):
        return str(result)[:800]
    if result.get('reply'):
        return str(result['reply'])
    if result.get('text') and not re.search(r'^\s*\{', str(result.get('text'))):
        return str(result['text'])
    if result.get('approval_required'):
        return (
            f"需要你审批：{result.get('operation') or result.get('ticket_id') or '高风险操作'}\n"
            f"原因：{result.get('reason') or '—'}\n"
            f"请点消息按钮，或说「批准」「拒绝」。"
        )
    if result.get('ok') is False:
        return f"未成功：{result.get('error') or result.get('message') or '未知错误'}"
    # 避免直接 dump JSON
    keys = [k for k in ('goal_id', 'status', 'ticket_id', 'mode', 'message') if result.get(k)]
    if keys:
        parts = [f"{k}={result.get(k)}" for k in keys]
        return '已处理：' + '，'.join(parts)
    return '已处理完成。需要细节可以说「查看详情」。'
