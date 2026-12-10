#!/usr/bin/env python3
"""VELTRIX 统一审批票 — 生成/持久化/关联/单次消费/过期/渠道隔离。

正式(prod)与测试(test)分目录存储；高风险缺必要字段不得出票/不得执行。
不修改 HARD_RISK / policy 风险等级定义。
"""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timezone, timedelta
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
BASE = ROOT / 'aos' / 'approvals'
PROD = BASE / 'prod'
TEST = BASE / 'test'
LEGACY = ROOT / 'aos' / 'goals' / 'approvals'  # 兼容旧 goal 票

# 高风险出票必填（缺一不可）
REQUIRED_HIGH = ('operation', 'reason', 'impact', 'risk', 'rollback')


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _dir(channel: str) -> Path:
    d = TEST if channel == 'test' else PROD
    d.mkdir(parents=True, exist_ok=True, mode=0o700)
    return d


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(path)


def _read(path: Path) -> dict:
    return json.loads(path.read_text(encoding='utf-8'))


def new_ticket_id() -> str:
    return 'AP-' + uuid.uuid4().hex[:12]


def _normalize_fields(*, operation, reason, impact, risk, rollback) -> dict:
    op = (operation or '').strip()
    rs = (reason or '').strip()
    im = (impact if isinstance(impact, str) else json.dumps(impact, ensure_ascii=False) if impact is not None else '').strip()
    rk = risk if isinstance(risk, str) else (
        (risk or {}).get('effective') or (risk or {}).get('tier') or (risk or {}).get('note')
        if isinstance(risk, dict) else None
    )
    rk = (str(rk) if rk is not None else '').strip()
    rb = (rollback or '').strip()
    return {
        'operation': op or None,
        'reason': rs or None,
        'impact': im or None,
        'risk': rk or None,
        'rollback': rb or None,
    }


def validate_high_fields(fields: dict) -> list[str]:
    missing = []
    for k in REQUIRED_HIGH:
        v = fields.get(k)
        if v is None or (isinstance(v, str) and not v.strip()) or v in ('None', 'null'):
            missing.append(k)
    return missing


def create_ticket(
    *,
    kind: str,
    subject_id: str,
    title: str,
    operation: str,
    reason: str,
    impact,
    risk,
    rollback: str,
    channel: str = 'prod',
    ttl_hours: float = 2.0,
    meta: dict | None = None,
    allow_incomplete: bool = False,
) -> dict:
    """创建单次审批票。高风险缺字段时默认拒绝出票（除非 allow_incomplete 仅用于诊断）。"""
    channel = 'test' if channel == 'test' else 'prod'
    fields = _normalize_fields(
        operation=operation, reason=reason, impact=impact, risk=risk, rollback=rollback)
    risk_l = (fields.get('risk') or '').lower()
    highish = risk_l in ('high', 'hard', 'critical') or '高' in risk_l
    missing = validate_high_fields(fields) if highish or kind in ('sentinel', 'goal', 'hard') else []
    if missing and not allow_incomplete:
        return {
            'ok': False,
            'error': 'missing_required_fields',
            'missing': missing,
            'note': '高风险任务缺少必要信息，不得执行、不得出票',
        }

    tid = new_ticket_id()
    ticket = {
        'ok': True,
        'id': tid,
        'channel': channel,
        'kind': kind,
        'subject_id': subject_id,
        'title': (title or operation or subject_id)[:200],
        'operation': fields['operation'],
        'reason': fields['reason'],
        'impact': fields['impact'],
        'risk': fields['risk'],
        'rollback': fields['rollback'],
        'status': 'pending',
        'single_use': True,
        'used': False,
        'created_at': now(),
        'expires_at': (datetime.now(timezone.utc) + timedelta(hours=ttl_hours)).isoformat(),
        'used_at': None,
        'actor': None,
        'note': None,
        'meta': meta or {},
        'nonce': uuid.uuid4().hex,
    }
    path = _dir(channel) / f'{tid}.json'
    _write(path, ticket)
    return ticket


def _search_paths(ticket_ref: str) -> list[Path]:
    ref = (ticket_ref or '').strip()
    if not ref:
        return []
    # strip optional slash commands / whitespace
    ref = ref.split()[0]
    if ref.startswith('/approve') or ref.startswith('/reject'):
        return []
    cands: list[Path] = []
    for base in (PROD, TEST, LEGACY):
        if not base.is_dir():
            continue
        exact = base / f'{ref}.json'
        if exact.is_file():
            cands.append(exact)
            continue
        # prefix match (AP-e90f / e90f909e / full hex)
        for p in base.glob('*.json'):
            stem = p.stem
            if stem == ref or stem.startswith(ref) or stem.replace('AP-', '').startswith(ref.replace('AP-', '')):
                cands.append(p)
    # unique by resolve
    seen = set()
    out = []
    for p in cands:
        r = str(p.resolve())
        if r not in seen:
            seen.add(r)
            out.append(p)
    return out


def load_ticket(ticket_ref: str, *, channel: str | None = None) -> dict:
    paths = _search_paths(ticket_ref)
    if channel:
        paths = [p for p in paths if channel in str(p)]
    if not paths:
        return {'ok': False, 'error': '审批票不存在'}
    if len(paths) > 1:
        # prefer prod pending exact AP-
        prod = [p for p in paths if '/prod/' in str(p)]
        if len(prod) == 1:
            paths = prod
        else:
            return {'ok': False, 'error': '审批票前缀歧义', 'matches': [p.stem for p in paths[:5]]}
    path = paths[0]
    ticket = _read(path)
    ticket['ok'] = True
    ticket['path'] = str(path)
    return ticket


def _expired(ticket: dict) -> bool:
    exp = ticket.get('expires_at')
    if not exp:
        return False
    try:
        return exp < now()
    except Exception:
        return False


def _consume(path: Path, ticket: dict, *, status: str, actor: str, note: str) -> dict:
    if ticket.get('used') or ticket.get('status') in ('used', 'approved', 'rejected'):
        return {'ok': False, 'error': '审批票已使用（非永久授权）', 'ticket_id': ticket.get('id')}
    if ticket.get('status') == 'deferred':
        # defer can later be approved — only block if used
        pass
    if _expired(ticket) and status != 'expired':
        ticket['status'] = 'expired'
        ticket['used'] = True
        ticket['used_at'] = now()
        _write(path, ticket)
        return {'ok': False, 'error': '审批票已过期', 'ticket_id': ticket.get('id')}
    if status in ('approved', 'rejected'):
        # single-use consume
        ticket['used'] = True
        ticket['status'] = 'used' if status == 'approved' else 'rejected'
        ticket['decision'] = status
        ticket['used_at'] = now()
        ticket['actor'] = actor
        ticket['note'] = (note or '')[:500]
    elif status == 'deferred':
        ticket['status'] = 'deferred'
        ticket['actor'] = actor
        ticket['note'] = (note or '')[:500]
        ticket['deferred_at'] = now()
    _write(path, ticket)
    return {'ok': True, 'ticket': ticket}


def approve(ticket_ref: str, *, actor: str = 'telegram', note: str = '',
            channel: str | None = None) -> dict:
    loaded = load_ticket(ticket_ref, channel=channel)
    if not loaded.get('ok'):
        return loaded
    path = Path(loaded['path'])
    ticket = _read(path)
    # high-risk incomplete must not execute even if somehow created
    fields = {k: ticket.get(k) for k in REQUIRED_HIGH}
    risk_l = (str(ticket.get('risk') or '')).lower()
    if risk_l in ('high', 'hard', 'critical') or ticket.get('kind') in ('sentinel', 'hard'):
        missing = validate_high_fields(fields)
        if missing:
            return {'ok': False, 'error': 'missing_required_fields', 'missing': missing,
                    'note': '缺少必要信息的高风险任务不得执行'}
    consumed = _consume(path, ticket, status='approved', actor=actor, note=note)
    if not consumed.get('ok'):
        return consumed
    ticket = consumed['ticket']
    # dispatch by kind（goal 的 run_goal 由 aos_goal.approve 调用，避免票已 used 二次校验失败）
    if ticket.get('kind') == 'goal':
        return {
            'ok': True,
            'ticket_id': ticket['id'],
            'decision': 'approved',
            'subject_id': ticket.get('subject_id'),
            'ticket': ticket,
        }
    if ticket.get('kind') == 'sentinel':
        from aos_sentinel_pool import update_status
        from aos_sentinel_cycle import run_cycle
        update_status(ticket['subject_id'], 'auto_approved',
                      user_feedback=note or 'approved_via_ticket',
                      approval_ticket=ticket['id'])
        cycle = run_cycle(trigger='ticket_approve')
        return {'ok': True, 'ticket_id': ticket['id'], 'decision': 'approved',
                'subject_id': ticket['subject_id'], 'cycle': {
                    'executed': cycle.get('executed'), 'await_user': cycle.get('await_user')}}
    return {'ok': True, 'ticket_id': ticket['id'], 'decision': 'approved', 'ticket': ticket}


def reject(ticket_ref: str, *, actor: str = 'telegram', note: str = '',
           channel: str | None = None) -> dict:
    loaded = load_ticket(ticket_ref, channel=channel)
    if not loaded.get('ok'):
        return loaded
    path = Path(loaded['path'])
    ticket = _read(path)
    consumed = _consume(path, ticket, status='rejected', actor=actor, note=note)
    if not consumed.get('ok'):
        return consumed
    ticket = consumed['ticket']
    if ticket.get('kind') == 'goal':
        import aos_goal
        # mark goal cancelled without re-using legacy reject path that needs same id file
        try:
            goal = aos_goal.load_goal(ticket['subject_id'])
            goal['status'] = 'cancelled'
            goal['pending_ticket'] = None
            goal['updated_at'] = now()
            aos_goal.save_goal(goal)
        except Exception as exc:  # noqa: BLE001
            return {'ok': True, 'ticket_id': ticket['id'], 'decision': 'rejected',
                    'warn': str(exc)[:160]}
    elif ticket.get('kind') == 'sentinel':
        from aos_sentinel_pool import update_status
        update_status(ticket['subject_id'], 'rejected',
                      user_feedback=note or 'rejected_via_ticket',
                      approval_ticket=ticket['id'])
    return {'ok': True, 'ticket_id': ticket['id'], 'decision': 'rejected',
            'subject_id': ticket.get('subject_id')}


def defer(ticket_ref: str, *, actor: str = 'telegram', note: str = '',
          channel: str | None = None) -> dict:
    loaded = load_ticket(ticket_ref, channel=channel)
    if not loaded.get('ok'):
        return loaded
    path = Path(loaded['path'])
    ticket = _read(path)
    if ticket.get('used'):
        return {'ok': False, 'error': '审批票已使用（非永久授权）'}
    if _expired(ticket):
        return {'ok': False, 'error': '审批票已过期'}
    consumed = _consume(path, ticket, status='deferred', actor=actor, note=note or 'deferred')
    if not consumed.get('ok'):
        return consumed
    ticket = consumed['ticket']
    if ticket.get('kind') == 'sentinel':
        from aos_sentinel_pool import update_status
        update_status(ticket['subject_id'], 'shelved',
                      user_feedback=note or 'deferred_via_ticket',
                      approval_ticket=ticket['id'])
    return {'ok': True, 'ticket_id': ticket['id'], 'decision': 'deferred',
            'subject_id': ticket.get('subject_id')}


def detail(ticket_ref: str, *, channel: str | None = None) -> dict:
    loaded = load_ticket(ticket_ref, channel=channel)
    if not loaded.get('ok'):
        return loaded
    t = loaded
    return {
        'ok': True,
        'ticket_id': t.get('id'),
        'text': format_message(t, verbose=True),
        'ticket': {k: t.get(k) for k in (
            'id', 'channel', 'kind', 'subject_id', 'title', 'operation', 'reason',
            'impact', 'risk', 'rollback', 'status', 'used', 'expires_at', 'created_at')},
    }


def list_pending(*, channel: str = 'prod', limit: int = 20) -> dict:
    base = _dir(channel)
    rows = []
    for p in sorted(base.glob('AP-*.json'), key=lambda x: x.stat().st_mtime, reverse=True):
        try:
            t = _read(p)
        except Exception:
            continue
        if t.get('channel') and t.get('channel') != channel:
            continue
        if t.get('used') or t.get('status') in ('used', 'rejected', 'expired'):
            continue
        if _expired(t):
            t['status'] = 'expired'
            t['used'] = True
            _write(p, t)
            continue
        if t.get('status') in ('pending', 'deferred'):
            rows.append(t)
        if len(rows) >= limit:
            break
    return {'ok': True, 'channel': channel, 'n': len(rows), 'tickets': rows}


def format_message(ticket: dict, *, verbose: bool = False) -> str:
    tid = ticket.get('id') or '?'
    lines = [
        '🔐 VELTRIX 审批请求' + ('（测试渠）' if ticket.get('channel') == 'test' else ''),
        f"票号：{tid}",
        f"关联：{ticket.get('kind')} / {ticket.get('subject_id')}",
        f"操作：{ticket.get('operation') or ticket.get('title') or '（未填）'}",
        f"原因：{ticket.get('reason') or '（未填）'}",
        f"影响：{ticket.get('impact') or '（未填）'}",
        f"风险：{ticket.get('risk') or '（未填）'}",
        f"回滚：{ticket.get('rollback') or '（未填）'}",
        f"状态：{ticket.get('status')}｜单次：{ticket.get('single_use')}｜过期：{ticket.get('expires_at')}",
    ]
    if verbose:
        lines.append(f"创建：{ticket.get('created_at')}")
        if ticket.get('meta'):
            lines.append('元数据：' + json.dumps(ticket.get('meta'), ensure_ascii=False)[:400])
    lines.append('')
    lines.append('请直接点下方按钮（无需手输票号）。也可：/approve %s' % tid)
    return '\n'.join(lines)


def inline_keyboard(ticket: dict) -> dict:
    """Telegram InlineKeyboard — 批准/拒绝/暂缓/详情。callback_data ≤64B。"""
    short = (ticket.get('id') or '')[:15]  # AP- + 12 hex
    # a=approve r=reject d=defer i=info
    return {
        'inline_keyboard': [[
            {'text': '✅ 批准', 'callback_data': f'ap:a:{short}'},
            {'text': '❌ 拒绝', 'callback_data': f'ap:r:{short}'},
        ], [
            {'text': '⏸ 暂缓', 'callback_data': f'ap:d:{short}'},
            {'text': '🔎 查看详情', 'callback_data': f'ap:i:{short}'},
        ]]
    }


def parse_callback(data: str) -> dict | None:
    m = re.match(r'^ap:([ardi]):(AP-[a-f0-9]{6,12}|[a-f0-9]{6,16})$', (data or '').strip())
    if not m:
        return None
    action = {'a': 'approve', 'r': 'reject', 'd': 'defer', 'i': 'detail'}[m.group(1)]
    return {'action': action, 'ticket': m.group(2)}


def ensure_ticket_for_sentinel_task(task: dict, *, channel: str = 'prod') -> dict:
    """高风险 SENTINEL 任务：若无有效票则生成并回写 task.approval_ticket。"""
    existing = (task.get('approval_ticket') or '').strip()
    if existing:
        loaded = load_ticket(existing, channel=channel)
        if loaded.get('ok') and not loaded.get('used') and loaded.get('status') in ('pending', 'deferred'):
            if not _expired(loaded):
                return loaded
    title = task.get('title') or task.get('id') or 'sentinel-task'
    reason = task.get('reason') or task.get('why') or task.get('source') or '高风险待确认'
    impact = task.get('impact') or (
        f"类别={task.get('category') or '未分类'}；资源={task.get('resources') or '未标注'}"
    )
    rollback = task.get('rollback') or '拒绝/暂缓即可；不扩大永久权限；不改 HARD_RISK'
    risk = task.get('risk') or 'high'
    op = task.get('operation') or f"执行 SENTINEL 任务：{title}"
    # fill blanks so high ticket can be created honestly
    ticket = create_ticket(
        kind='sentinel',
        subject_id=task['id'],
        title=str(title)[:200],
        operation=str(op)[:300],
        reason=str(reason)[:500],
        impact=impact,
        risk=risk,
        rollback=str(rollback)[:400],
        channel=channel,
        meta={'fingerprint': task.get('fingerprint'), 'evidence': task.get('evidence')},
    )
    return ticket


def pending_summary_text(channel: str = 'prod') -> str:
    lst = list_pending(channel=channel, limit=15)
    if not lst.get('tickets'):
        return f'当前无待审批事项（渠道 {channel}）。'
    lines = [f'待审批（{channel}）共 {lst["n"]} 条：', '']
    for t in lst['tickets']:
        lines.append(f"· {t.get('id')}｜{t.get('risk')}｜{(t.get('operation') or t.get('title') or '')[:60]}")
        lines.append(f"  关联 {t.get('subject_id')}｜过期 {t.get('expires_at')}")
    lines.append('')
    lines.append('可直接说「批准」「拒绝」「暂缓」「看看详情」；或点审批消息按钮（无需手输票号）。')
    return '\n'.join(lines)


_AP_ID = re.compile(r'(AP-[a-f0-9]{6,16}|ST-[a-f0-9]{6,16}|[a-f0-9]{8,32})', re.I)

# 自由语言：批准/拒绝/暂缓/详情/待办（中英同义；避免 \b 卡中文）
_NL_LIST = re.compile(
    r'(有哪些|还有哪些|查看|列出|给我看|显示|查一下|看看)?.{0,8}'
    r'(待审批|待批准|待办审批|审批(列表|队列|事项|待办)?|pending\s*approvals?)|'
    r'(list|show|what).{0,12}(pending|approvals?)|'
    r'^(审批|待办|待审批|approvals?|pending)\s*[?？!！.。]*$',
    re.I,
)
_NL_APPROVE = re.compile(
    r'(?<![不未否])(请|麻烦)?(帮我|帮忙)?(批准|同意|通过|准了|准许|放行|可以执行|执行吧|批准吧|'
    r'ok\s*approve|approve|lgtm|ship\s*it|go\s*ahead)(吧|了|一下|这个|该票|此票|该任务)?'
    r'(.{0,32}(AP-|ST-|票|这个|该|此|任务))?'
    r'|^(好的?|可以|行|准|ok|yes|yep|do\s*it)\s*[!！.。]?$',
    re.I,
)
_NL_REJECT = re.compile(
    r'(请|麻烦)?(帮我|帮忙)?(拒绝|否决|不同意|不要执行|不要做|别做|别执行|取消执行|驳回|打回|'
    r'reject|deny|nope)(吧|了|一下|这个|该票|此票|该任务)?'
    r'(.{0,32}(AP-|ST-|票|这个|该|此|任务))?'
    r'|(?<![a-z])(不要|取消)(?![a-zA-Z])(.{0,16}(AP-|ST-|票|这个|该|此|审批|任务))?',
    re.I,
)
_NL_DEFER = re.compile(
    r'(请|麻烦)?(帮我|帮忙)?(暂缓|搁置|先放着|以后再说|下周再|先别做|先别|先等等|晚点再|缓一缓|'
    r'defer|snooze|hold|later)(吧|了|一下|这个|该票|此票)?'
    r'(.{0,32}(AP-|ST-|票|这个|该|此|任务))?',
    re.I,
)
_NL_DETAIL = re.compile(
    r'(请|麻烦)?(帮我|帮忙)?(查看|看看|看一下)?(详情|详细(信息|说明)?|为什么要|凭什么|什么影响|'
    r'风险说明|detail|inspect|explain)(吧|一下|这个|该票)?'
    r'|^(详情|detail|为什么|影响)\s*[?？!！.。]*$',
    re.I,
)


def _extract_ref(text: str) -> str | None:
    m = _AP_ID.search(text or '')
    return m.group(1) if m else None


def _sole_pending(channel: str = 'prod') -> dict | None:
    rows = list_pending(channel=channel, limit=5).get('tickets') or []
    if len(rows) == 1:
        return rows[0]
    return None


def resolve_ticket_ref(ref: str | None, *, channel: str = 'prod') -> dict:
    """解析票号或 ST-任务号 → 审批票；无票号时若仅 1 条待办则自动绑定。"""
    if ref:
        loaded = load_ticket(ref, channel=channel)
        if loaded.get('ok'):
            return loaded
        # ST- 任务 → 找绑定票
        if ref.upper().startswith('ST-') or ref.startswith('ST-'):
            for t in (list_pending(channel=channel, limit=30).get('tickets') or []):
                if t.get('subject_id') == ref or (t.get('subject_id') or '').startswith(ref):
                    return load_ticket(t['id'], channel=channel)
        # 再试 prod+test
        loaded = load_ticket(ref)
        if loaded.get('ok'):
            return loaded
        return {'ok': False, 'error': '审批票不存在', 'ref': ref}
    sole = _sole_pending(channel=channel)
    if sole:
        return load_ticket(sole['id'], channel=channel)
    pending = list_pending(channel=channel, limit=8)
    if (pending.get('n') or 0) > 1:
        return {
            'ok': False,
            'error': 'ambiguous_pending',
            'reply': '有多条待审批，请点对应消息按钮，或说「批准 AP-xxxx」。\n'
                     + pending_summary_text(channel),
        }
    return {'ok': False, 'error': '无待审批事项', 'reply': pending_summary_text(channel)}


def handle_nl(text: str, *, actor: str = 'telegram', channel: str = 'prod') -> dict | None:
    """自由语言审批意图。匹配则返回处理结果；不匹配返回 None。"""
    t = (text or '').strip()
    if not t or t.startswith('/'):
        return None
    # 列表查询
    if _NL_LIST.search(t) and not _NL_APPROVE.search(t) and not _NL_REJECT.search(t):
        return {'ok': True, 'decision': 'list', 'reply': pending_summary_text(channel),
                'text': pending_summary_text(channel)}

    # 拒绝优先于批准，避免「不同意」被「同意」误匹配
    action = None
    if _NL_REJECT.search(t):
        action = 'reject'
    elif _NL_APPROVE.search(t):
        action = 'approve'
    elif _NL_DEFER.search(t):
        action = 'defer'
    elif _NL_DETAIL.search(t):
        action = 'detail'
    else:
        return None

    ref = _extract_ref(t)
    resolved = resolve_ticket_ref(ref, channel=channel)
    if not resolved.get('ok'):
        return {
            'ok': False,
            'decision': action,
            'error': resolved.get('error'),
            'reply': resolved.get('reply') or resolved.get('error') or '审批票不存在',
        }
    tid = resolved.get('id')
    if action == 'detail':
        d = detail(tid, channel=channel)
        return {'ok': d.get('ok', True), 'decision': 'detail', 'ticket_id': tid,
                'reply': d.get('text'), 'text': d.get('text')}
    if action == 'approve':
        r = approve(tid, actor=actor, note=f'nl:{t[:120]}', channel=channel)
    elif action == 'reject':
        r = reject(tid, actor=actor, note=f'nl:{t[:120]}', channel=channel)
    else:
        r = defer(tid, actor=actor, note=f'nl:{t[:120]}', channel=channel)
    if r.get('ok'):
        r['reply'] = f"已{ {'approve':'批准','reject':'拒绝','defer':'暂缓'}[action] } {tid}"
    else:
        r['reply'] = r.get('error') or '审批失败'
    return r


def dispatch_callback(action: str, ticket_ref: str, *, actor: str) -> dict:
    if action == 'approve':
        return approve(ticket_ref, actor=actor, note='telegram_button')
    if action == 'reject':
        return reject(ticket_ref, actor=actor, note='telegram_button')
    if action == 'defer':
        return defer(ticket_ref, actor=actor, note='telegram_button')
    if action == 'detail':
        return detail(ticket_ref)
    return {'ok': False, 'error': 'unknown_action'}
