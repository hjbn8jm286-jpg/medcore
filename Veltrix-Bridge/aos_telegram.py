#!/usr/bin/env python3
"""VELTRIX AOS · Telegram 远程指挥（用户授权后启用）。

安全模型：
- 需存在 control/ENABLE_TELEGRAM
- Bot token 仅存 ~/.veltrix-aos-telegram-bot-token（0600），不写日志
- 仅响应 allowlist 中的 chat_id；用 /pair <code> 绑定
- 出站长轮询 api.telegram.org，不开放本机公网入站
- 危险动作 stop/resume 需要消息含 confirm
"""
from __future__ import annotations

import argparse
import json
import re
import secrets
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
ENABLE = ROOT / 'aos' / 'control' / 'ENABLE_TELEGRAM'
CFG = ROOT / 'aos' / 'remote' / 'telegram.json'
STATUS = ROOT / 'aos' / 'remote' / 'TELEGRAM-STATUS.json'
TOKEN_FILE = Path.home() / '.veltrix-aos-telegram-bot-token'
PAIR_FILE = ROOT / 'aos' / 'remote' / 'telegram-pair.code'
API = 'https://api.telegram.org'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def enabled() -> bool:
    return ENABLE.is_file()


def load_cfg() -> dict:
    if CFG.is_file():
        return json.loads(CFG.read_text(encoding='utf-8'))
    return {
        'allowed_chat_ids': [],
        'owner_note': '',
        'commands': ['overview', 'status', 'select', 'stop', 'resume', 'help'],
    }


def save_cfg(cfg: dict) -> None:
    CFG.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    CFG.write_text(json.dumps(cfg, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    CFG.chmod(0o600)


def read_token() -> str:
    if not TOKEN_FILE.is_file():
        raise SystemExit('缺少 Bot token 文件：%s\n请把 BotFather 发的 token 写入该文件后 chmod 600' % TOKEN_FILE)
    token = TOKEN_FILE.read_text(encoding='utf-8').strip()
    if not token or ':' not in token:
        raise SystemExit('token 文件无效')
    return token


def api(token: str, method: str, payload: dict | None = None, timeout: int = 60) -> dict:
    url = '%s/bot%s/%s' % (API, token, method)
    data = None
    headers = {}
    if payload is not None:
        data = json.dumps(payload).encode('utf-8')
        headers['Content-Type'] = 'application/json'
    req = urllib.request.Request(url, data=data, headers=headers, method='POST' if data else 'GET')
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            body = json.loads(resp.read().decode('utf-8'))
    except urllib.error.HTTPError as exc:
        raw = exc.read().decode('utf-8', errors='replace')[:300]
        raise RuntimeError('Telegram API HTTP %s: %s' % (exc.code, raw)) from exc
    if not body.get('ok'):
        raise RuntimeError('Telegram API error: %s' % body)
    return body['result']


def send(token: str, chat_id: int, text: str, reply_markup: dict | None = None) -> dict | None:
    # Telegram message limit ~4096
    chunk = text if len(text) <= 3500 else text[:3490] + '\n…(截断)'
    payload = {'chat_id': chat_id, 'text': chunk}
    if reply_markup:
        payload['reply_markup'] = reply_markup
    return api(token, 'sendMessage', payload)


def answer_callback(token: str, callback_query_id: str, text: str = '') -> None:
    api(token, 'answerCallbackQuery', {
        'callback_query_id': callback_query_id,
        'text': (text or '')[:180],
        'show_alert': False,
    })


def format_result(action: str, result: dict) -> str:
    """把远程结果压成可读短文，避免整段 JSON 刷屏。"""
    if not isinstance(result, dict):
        return str(result)[:3500]
    # 禁止把 project_budget_exhausted / parallel_slots_full 等英文码直接甩给用户
    err = str(result.get('error') or result.get('error_code') or '')
    banned = ('project_budget_exhausted', 'parallel_slots_full', '目标未受理')
    if any(b in err for b in banned[:2]) or any(b in str(result.get('reply') or '') for b in banned):
        if result.get('reply') and '内部并发席位' in str(result.get('reply')):
            return str(result.get('reply'))[:3500]
        try:
            from aos_liberty_semantic import user_facing_block_zh
            return user_facing_block_zh(
                error_code='parallel_slots_full',
                project_id=result.get('project_id'),
                block='parallel_slots',
                solution=(
                    '限制类型是 VELTRIX 内部项目并发席位，不是 AI 服务商额度或真钱。'
                    '查进度/查预算/审批/取消仍可用；工程任务可进等待队列。'
                    '设备连接请说「无线连接 iPad」；模块续作请说「继续 OMNIVERSE」。'
                ),
            )[:3500]
        except Exception:
            return (
                '暂时无法立刻执行新的工程目标：内部并发席位已满'
                '（不是服务商额度/真钱花光）。\n'
                '可说「查看预算」「为什么不执行」。设备/模块指令请直接说。'
            )
    if not result.get('ok', True) and result.get('error') and not result.get('reply'):
        e = str(result.get('error'))
        if e in ('project_budget_exhausted', 'parallel_slots_full'):
            try:
                from aos_liberty_semantic import user_facing_block_zh
                return user_facing_block_zh(
                    error_code='parallel_slots_full',
                    project_id=result.get('project_id'),
                    block='parallel_slots',
                    solution='查预算/审批/取消仍可用；工程任务可进等待队列。',
                )[:3500]
            except Exception:
                return '暂时无法立刻执行：内部并发席位已满（非服务商额度）。可说「查看预算」。'
        return '失败：%s' % e
    if action in ('nexus', 'nl', 'liberty'):
        if result.get('reply'):
            rep = str(result.get('reply'))
            if '目标未受理' in rep or 'project_budget_exhausted' in rep:
                try:
                    from aos_liberty_semantic import user_facing_block_zh
                    return user_facing_block_zh(
                        error_code='parallel_slots_full',
                        project_id=result.get('project_id'),
                        block='parallel_slots',
                        solution='任务可进等待队列；查预算/审批/取消仍可用。',
                    )[:3500]
                except Exception:
                    return rep.replace('目标未受理：project_budget_exhausted',
                                      '内部并发席位已满（非服务商额度）。可说「查看预算」。')[:3500]
            return rep[:3500]
        try:
            from aos_liberty_report import humanize_result
            return humanize_result(action, result)[:3500]
        except Exception:
            return json.dumps(result, ensure_ascii=False, indent=2)[:3200]
    if action in ('voice-test', 'voice-probe', 'nexus-voice'):
        voice = result.get('voice') or result
        if voice.get('verified') or voice.get('ok'):
            return (
                '语音识别自检\n'
                'verified: %s\n'
                'backend: %s\n'
                '识别: %s\n'
                '期望: %s'
                % (
                    voice.get('verified', voice.get('ok')),
                    voice.get('primary') or voice.get('backend'),
                    voice.get('probe_text') or voice.get('text'),
                    voice.get('expected') or '',
                )
            )
        return '语音识别不可用：%s' % (voice.get('error') or json.dumps(voice, ensure_ascii=False)[:800])
    if action in ('matrix', 'matrix-run'):
        try:
            from aos_genesis import matrix_status_zh
            base = matrix_status_zh()
        except Exception:
            base = ''
        if result.get('report'):
            counts = (result.get('report') or {}).get('counts') or {}
            return (
                base + '\n\n【本轮重跑摘要】\n'
                + json.dumps(counts, ensure_ascii=False)[:1200]
            )[:3500]
        if result.get('latest'):
            return (base + f"\n报告文件：{result.get('latest')}")[:3500]
        if result.get('reply'):
            return str(result.get('reply'))[:3500]
        return (base or json.dumps(result, ensure_ascii=False)[:2000])[:3500]
    if action == 'workbench':
        wb = result.get('workbench') or result
        lines = ['VELTRIX 工作台', '']
        if wb.get('now_doing'):
            lines.append('正在做：')
            for x in wb['now_doing'][:5]:
                lines.append('· %s' % x)
        if wb.get('ais_working'):
            lines.append('AI：')
            for a in wb['ais_working']:
                lines.append('· %s 待读=%s' % (a.get('agent'), a.get('pending_msg')))
        if wb.get('suggest_next'):
            lines.append('建议下一步：')
            for s in wb['suggest_next'][:5]:
                lines.append('· %s' % s)
        lines.append('')
        lines.append('直接发自然语言指令即可。发「你现在能帮我做什么？」查看能力。')
        return '\n'.join(lines)[:3500]
    if action in ('goal', 'select', 'approve', 'reject', 'goal-status', 'approvals', 'pending'):
        if result.get('approval_required') or result.get('ticket_id'):
            try:
                import aos_approval
                tid = result.get('ticket_id')
                if tid:
                    det = aos_approval.detail(tid)
                    if det.get('ok'):
                        return det.get('text') or format_result('status', result)
            except Exception:
                pass
            return (
                '需要你批准（单次）\n'
                '票号: %s\n'
                '风险: %s\n'
                '影响: %s\n'
                '操作: %s\n'
                '请点消息下方按钮（无需手输票号）'
                % (
                    result.get('ticket_id'),
                    result.get('risk') if not isinstance(result.get('risk'), dict)
                    else (result.get('risk') or {}).get('effective') or (result.get('risk') or {}).get('note'),
                    result.get('impact') if not isinstance(result.get('impact'), (dict, list))
                    else json.dumps(result.get('impact'), ensure_ascii=False)[:400],
                    json.dumps(result.get('operations'), ensure_ascii=False)[:800]
                    if result.get('operations') else result.get('operation'),
                )
            )
        if action in ('approvals', 'pending') and result.get('text'):
            return str(result.get('text'))[:3500]
        if result.get('decision') or result.get('ticket_id'):
            return (
                '审批结果：%s\n票号：%s\n%s'
                % (
                    result.get('decision') or ('ok' if result.get('ok') else '失败'),
                    result.get('ticket_id') or '',
                    result.get('error') or result.get('reply') or '',
                )
            )[:3500]
        return 'Goal\n' + json.dumps(result, ensure_ascii=False, indent=2)[:3200]
    if action == 'overview':
        ov = result.get('overview') or {}
        lines = ['AOS 概览']
        for key in ('pressure', 'vosd', 'nodes_online', 'swap_percent', 'mode', 'note'):
            if key in ov:
                lines.append('%s: %s' % (key, ov.get(key)))
        if len(lines) == 1:
            # fallback compact json
            return 'AOS 概览\n' + json.dumps(ov, ensure_ascii=False, indent=2)[:3200]
        extra = {k: v for k, v in ov.items() if k not in ('pressure', 'vosd', 'nodes_online', 'swap_percent', 'mode', 'note')}
        if extra:
            lines.append(json.dumps(extra, ensure_ascii=False)[:2000])
        return '\n'.join(lines)
    if action == 'status':
        st = result.get('status') or result
        return '控制状态\n' + json.dumps(st, ensure_ascii=False, indent=2)[:3200]
    if action == 'projects':
        lines = ['项目注册中心']
        for p in result.get('projects') or []:
            lines.append('- %s (%s) prio=%s queue=%s stats=%s' % (
                p.get('id'), p.get('name'), p.get('priority'),
                p.get('queue_len'), p.get('stats')))
        alloc = result.get('alloc') or {}
        lines.append('席位 total=%s by=%s' % (alloc.get('total'), json.dumps(alloc.get('by_project') or {}, ensure_ascii=False)))
        return '\n'.join(lines)[:3500]
    if action in ('rd', 'rd-cycle'):
        c = result.get('cycle') or {}
        return (
            'R&D 循环\n'
            'ok=%s status=%s\n'
            'item=%s\n'
            'branch=%s\n'
            'tests=%s\n'
            'report=%s\n'
            '合并：须审批（未自动合并）'
            % (
                result.get('ok'), c.get('status'),
                ((c.get('item') or {}).get('title') or '')[:80],
                ((c.get('branch') or {}).get('branch') or ''),
                (c.get('tests') or {}).get('ok'),
                c.get('report'),
            )
        )[:3500]
    if action == 'rd-backlog':
        items = ((result.get('backlog') or {}).get('items') or [])[:12]
        lines = ['研发积压 %d' % len(((result.get('backlog') or {}).get('items') or []))]
        for it in items:
            lines.append('- [%s] %s (%s)' % (it.get('status'), it.get('id'), (it.get('title') or '')[:60]))
        return '\n'.join(lines)[:3500]
    if action in ('media', 'media-prepare'):
        pub = result.get('publish') or {}
        return (
            'Media Director\n'
            'campaign=%s status=%s\n'
            'channels=%s shots=%s\n'
            'auto=%s executed=%s\n'
            '内审=%s'
            % (
                result.get('campaign_id'), result.get('status'),
                result.get('channels'), result.get('screenshots'),
                result.get('auto_publish_enabled'), pub.get('executed'),
                (result.get('review') or {}).get('verdict') or (result.get('review') or {}).get('status'),
            )
        )[:3500]
    if action == 'media-publish-request':
        t = result.get('ticket') or {}
        return (
            '发布\n'
            'ticket=%s\n'
            'campaign=%s\n'
            'auto=%s executed=%s\n'
            '%s'
            % (
                t.get('ticket_id'), t.get('campaign_id'),
                result.get('auto_publish'), result.get('executed'),
                result.get('message') or '',
            )
        )[:3500]
    if action in ('media-auto-enable', 'media-auto-disable', 'media-auto-status'):
        return 'Media 自动发布：enabled=%s' % (
            result.get('auto_publish') if 'auto_publish' in result else result.get('enabled')
        )
    if action in ('evolve', 'evolve-cycle'):
        return (
            '进化沙箱\n'
            'ok=%s proposal=%s exp=%s\n'
            'improved=%s promoted=%s\n'
            'HARD_RISK=%s\n'
            '%s'
            % (
                result.get('ok'), result.get('proposal_id'), result.get('experiment_id'),
                result.get('improved'), result.get('promoted'),
                result.get('touched_hard_risk'),
                ((result.get('suggestion') or {}).get('summary') or '')[:200],
            )
        )[:3500]
    if action == 'evolve-list':
        lines = ['进化提案']
        for row in (result.get('proposals') or [])[:10]:
            lines.append('- %s [%s] %s' % (row.get('id'), row.get('status'), (row.get('title') or '')[:50]))
        return '\n'.join(lines)[:3500]
    if action in ('longrun', 'scorecard', 'metrics'):
        sc = result.get('scores') or {}
        nw = result.get('nightwalk') or {}
        return (
            '生产力评分卡\n'
            '7d=%s  30d=%s  long=%s\n'
            '夜行波次 %s/%s\n'
            '主指标见报告（AI次数/VM非主成功）\n'
            '%s'
            % (
                sc.get('7d'), sc.get('30d'), sc.get('long'),
                nw.get('completed_waves'), nw.get('total_tracked'),
                result.get('report') or '',
            )
        )[:3500]
    if action == 'channels':
        ch = (result.get('channels') or {})
        lines = ['通道']
        for name, info in ch.items():
            if isinstance(info, dict):
                lines.append('- %s: %s' % (name, info.get('status')))
            else:
                lines.append('- %s: %s' % (name, info))
        return '\n'.join(lines)
    if action == 'select':
        dec = result.get('decision') or {}
        mode = dec.get('mode') or dec.get('selected') or dec.get('id')
        return '已选择模式：%s\n%s' % (mode, json.dumps(result, ensure_ascii=False, indent=2)[:3000])
    if action in ('stop', 'resume'):
        return '%s 完成\n%s' % (action, json.dumps(result, ensure_ascii=False, indent=2)[:3000])
    return json.dumps(result, ensure_ascii=False, indent=2)[:3500]


def write_status(obj: dict) -> None:
    STATUS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    obj = dict(obj)
    obj.setdefault('pid', None)
    STATUS.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')


def parse_command(text: str) -> tuple[str, dict]:
    raw = (text or '').strip()
    if not raw:
        return 'help', {}
    # 夜莺：非斜杠自然语言优先走 Nexus Human Link（保留 / 高级命令）
    if not raw.startswith('/'):
        low = raw.lower().strip()
        # 仍识别少量裸命令词，避免打断旧习惯
        bare = low.split(maxsplit=1)[0]
        if bare in (
            'pair', 'overview', 'status', 'channels', 'goal', 'project', 'projects',
            'rd', 'rdbacklog', 'media', 'mediapublish', 'mediaauto', 'evolve',
            'longrun', 'scorecard', 'metrics', 'xstatus', 'xverify', 'xpost',
            'approve', 'reject', 'goalstatus', 'stop', 'resume', 'help', 'start',
            'nexus', 'workbench', 'voicetest', 'voiceprobe', 'menu', '菜单',
            'matrix', 'matrix-run', 'matrixrun', 'handoff', 'sentinel-cycle',
            'sentinelcycle', 'cortex-bootstrap',
        ):
            parts = raw.split(maxsplit=1)
            cmd = parts[0].lower()
            rest = parts[1] if len(parts) > 1 else ''
        else:
            return 'nexus', {'text': raw}
    else:
        parts = raw.split(maxsplit=1)
        cmd = parts[0][1:].split('@')[0].lower()
        rest = parts[1] if len(parts) > 1 else ''

    if cmd in ('start', 'help'):
        return 'help', {}
    if cmd == 'nexus':
        return 'nexus', {'text': rest.strip() or '你现在能帮我做什么？'}
    if cmd == 'workbench':
        return 'workbench', {}
    if cmd in ('menu', '菜单'):
        return 'menu', {}
    if cmd in ('voicetest', 'voice-test'):
        return 'voice-test', {'quick': False}
    if cmd in ('voiceprobe', 'voice-probe'):
        return 'voice-probe', {}
    if cmd == 'pair':
        return 'pair', {'code': rest.strip()}
    if cmd in ('overview', 'status', 'channels'):
        return cmd, {}
    if cmd in ('goal', 'select'):
        return 'goal', {'objective': rest.strip(), 'enqueue': True, 'auto_run': True}
    if cmd == 'project':
        # /project medcore 只读巡检…
        parts = rest.strip().split(None, 1)
        if len(parts) < 2:
            return 'nexus', {
                'text': (
                    '项目命令用法：/project <项目id> <目标>\n'
                    '例：/project veltrix 只读说明项目席位\n'
                    '也可直接说自然语言，或先问「有哪些项目」。'
                )
            }
        return 'goal', {'project_id': parts[0].strip().lower(),
                        'objective': parts[1].strip(), 'enqueue': True, 'auto_run': True}
    if cmd in ('matrix', 'matrix-run', 'matrixrun'):
        run = 1 if ('run' in cmd or re.search(r'\brun\b|重跑', rest, re.I)) else 0
        return 'matrix', {'run': run, 'text': rest}
    if cmd in ('handoff', 'nexus-handoff'):
        return 'nexus-handoff', {'text': rest or 'handoff', 'from': 'cursor', 'to': 'codex'}
    if cmd in ('sentinel-cycle', 'sentinelcycle'):
        return 'sentinel-cycle', {'trigger': 'telegram'}
    if cmd in ('cortex-bootstrap', 'cortexbootstrap'):
        return 'cortex-bootstrap', {}
    if cmd == 'projects':
        return 'projects', {}
    if cmd == 'rd':
        # /rd [project]
        pid = (rest.strip().split() or ['veltrix'])[0].lower()
        return 'rd', {'project_id': pid}
    if cmd == 'rdbacklog':
        return 'rd-backlog', {'project_id': (rest.strip() or 'veltrix')}
    if cmd == 'media':
        topic = rest.strip() or '产品更新素材准备'
        return 'media-prepare', {'topic': topic, 'product': 'MedCore'}
    if cmd == 'mediapublish':
        return 'media-publish-request', {'id': rest.strip()}
    if cmd == 'mediaauto':
        arg = (rest.strip().split() or ['status'])[0].lower()
        if arg in ('on', 'enable', '1', 'true'):
            return 'media-auto-enable', {'note': 'telegram /mediaauto on', 'by': 'user'}
        if arg in ('off', 'disable', '0', 'false'):
            return 'media-auto-disable', {}
        return 'media-auto-status', {}
    if cmd in ('longrun', 'scorecard', 'metrics'):
        return 'longrun', {}
    if cmd == 'xstatus':
        return 'x-status', {}
    if cmd == 'xverify':
        return 'x-verify', {}
    if cmd == 'xpost':
        return 'x-post', {'text': rest.strip()}
    if cmd == 'evolve':
        sub = (rest.strip().split() or ['cycle'])[0].lower()
        if sub in ('cycle', 'run', ''):
            return 'evolve-cycle', {}
        if sub == 'list':
            return 'evolve-list', {}
        if sub == 'stop':
            return 'evolve-stop', {}
        if sub == 'resume':
            return 'evolve-resume', {}
        if sub == 'promote':
            parts = rest.strip().split()
            return 'evolve-promote', {'id': parts[1] if len(parts) > 1 else ''}
        if sub == 'rollback':
            parts = rest.strip().split()
            return 'evolve-rollback', {'id': parts[1] if len(parts) > 1 else ''}
        return 'evolve-cycle', {}
    if cmd == 'approve':
        return 'approve', {'ticket': rest.strip()}
    if cmd == 'reject':
        return 'reject', {'ticket': rest.strip()}
    if cmd in ('approvals', 'pending', '待审批'):
        return 'approvals', {'channel': 'prod'}
    if cmd == 'goalstatus':
        return 'goal-status', {'id': rest.strip() or None}
    if cmd == 'stop':
        return 'stop', {'confirm': 'confirm' in raw.lower(), 'reason': 'telegram'}
    if cmd == 'resume':
        return 'resume', {'confirm': 'confirm' in raw.lower(), 'reason': 'telegram'}
    # bare objective line → Nexus（再由 Nexus 决定 goal / 查询 / 交接）
    if len(raw) >= 4 and cmd not in ('stop', 'resume', 'pair', 'approve', 'reject', 'projects'):
        return 'nexus', {'text': raw}
    return 'help', {}


def help_text() -> str:
    return (
        'VELTRIX Nexus · 移动指挥中心\n'
        '\n'
        '直接说中文（或中英混合）即可，不必记命令，例如：\n'
        '· 你们今天都干啥了？ / 简单说。 / 详细讲讲。\n'
        '· 让他们继续干。 / 让 Codex 接手刚才 Cursor 的工作。\n'
        '· 你们三个商量一下，给我最好的方案。\n'
        '· 看看还有什么值得优化的。 / 开展隔离实验\n'
        '· 切换到 F5 / 暂停全部自主 / 恢复自主\n'
        '· 晨报改成九点 / 报告频率\n'
        '· /menu 打开可视化菜单\n'
        '\n'
        '快捷：/menu  /workbench  /nexus <话>  /voicetest 语音自检\n'
        '高级命令（仍可用）：\n'
        '/overview /status /projects /project <id> <目标>\n'
        '/rd /rdbacklog /media /mediapublish /mediaauto\n'
        '/evolve /longrun /xstatus /xverify /xpost\n'
        '/goal <目标>  /approvals 查看待审批\n'
        '高风险审批：消息下方按钮「批准/拒绝/暂缓/详情」（无需手输票号）\n'
        '兼容：/approve <AP-票号> /reject <AP-票号>\n'
        '/stop confirm /resume confirm /pair <码>\n'
        '\n'
        '语音：直接发语音消息即可（会先回显识别结果再执行）。\n'
        '高风险/HARD_RISK 仍须独立单次审批；紧急停止须文字 /stop confirm。\n'
        '测试审批与正式审批隔离（test/prod 分渠）。'
    )


def dispatch(action: str, body: dict) -> dict:
    import aos_remote
    return aos_remote.handle_command(action, body)


def handle_callback_query(token: str, cfg: dict, cq: dict) -> None:
    """按钮回调：LIBERTY 菜单 + 审批票（身份校验）。"""
    import aos_approval
    cq_id = cq.get('id')
    data = cq.get('data') or ''
    msg = cq.get('message') or {}
    chat = msg.get('chat') or {}
    chat_id = chat.get('id')
    from_user = cq.get('from') or {}
    allowed = set(int(x) for x in cfg.get('allowed_chat_ids') or [])
    if chat_id is None or int(chat_id) not in allowed:
        answer_callback(token, cq_id, '未授权')
        return

    # LIBERTY 可视化菜单
    if str(data).startswith('lb:'):
        try:
            from aos_liberty_menu import parse_callback, handle_callback
            parsed_lb = parse_callback(data)
            if not parsed_lb:
                answer_callback(token, cq_id, '无效菜单')
                return
            result = handle_callback(parsed_lb, chat_id=chat_id)
            answer_callback(token, cq_id, 'OK')
            send(token, int(chat_id), result.get('reply') or '已处理',
                 reply_markup=result.get('markup'))
        except Exception as exc:  # noqa: BLE001
            answer_callback(token, cq_id, '失败')
            send(token, int(chat_id), '菜单处理失败：%s' % str(exc)[:200])
        return

    # 交接按钮
    if str(data).startswith('ho:'):
        try:
            from aos_nexus_handoff import handle_callback as ho_cb
            result = ho_cb(str(data), actor=f'tg:{from_user.get("id") or chat_id}')
            answer_callback(token, cq_id, 'OK' if result.get('ok') else '失败')
            send(token, int(chat_id), result.get('reply') or '已处理',
                 reply_markup=result.get('markup'))
        except Exception as exc:  # noqa: BLE001
            answer_callback(token, cq_id, '失败')
            send(token, int(chat_id), '交接操作失败：%s' % str(exc)[:200])
        return

    # 节点只读探测按钮
    if str(data).startswith('np:'):
        try:
            from aos_node_probe import handle_callback as np_cb
            result = np_cb(str(data))
            answer_callback(token, cq_id, 'OK' if result.get('ok', True) else '失败')
            send(token, int(chat_id), result.get('reply') or '已处理',
                 reply_markup=result.get('markup'))
        except Exception as exc:  # noqa: BLE001
            answer_callback(token, cq_id, '失败')
            send(token, int(chat_id), '节点探测失败：%s' % str(exc)[:200])
        return

    # 设备/网关按钮
    if str(data).startswith('omni:'):
        try:
            from aos_omniverse import handle_callback as om_cb
            result = om_cb(str(data))
            answer_callback(token, cq_id, 'OK' if result.get('ok', True) else '失败')
            send(token, int(chat_id), result.get('reply') or '已处理',
                 reply_markup=result.get('markup'))
        except Exception as exc:  # noqa: BLE001
            answer_callback(token, cq_id, '失败')
            send(token, int(chat_id), '设备操作失败：%s' % str(exc)[:200])
        return

    # 预算控制台按钮
    if str(data).startswith('budget:'):
        try:
            from aos_budget_director import (
                snapshot, explain_zh, reconcile_stale_slots, resume_wait_queue,
                list_wait_queue, handle_nl,
            )
            action_b = str(data).split(':', 1)[1]
            if action_b == 'view':
                reply = explain_zh(snapshot())
                markup = {'inline_keyboard': [[
                    {'text': '释放僵尸席位', 'callback_data': 'budget:reconcile'},
                    {'text': '重试等待队列', 'callback_data': 'budget:resume'},
                ]]}
            elif action_b == 'why':
                reply = '【阻塞原因】\n' + explain_zh(snapshot())
                markup = {'inline_keyboard': [[
                    {'text': '查看等待队列', 'callback_data': 'budget:queue'},
                    {'text': '释放僵尸席位', 'callback_data': 'budget:reconcile'},
                ]]}
            elif action_b == 'queue':
                w = list_wait_queue(limit=15)
                lines = [f'等待队列 {w.get("n") or 0} 项：']
                for e in (w.get('waiting') or []):
                    lines.append(f"· {e.get('id')} [{e.get('project_id')}] {(e.get('objective') or '')[:48]}")
                if not (w.get('waiting') or []):
                    lines.append('（当前为空）')
                reply = '\n'.join(lines)
                markup = {'inline_keyboard': [[
                    {'text': '重试等待队列', 'callback_data': 'budget:resume'},
                    {'text': '查看预算', 'callback_data': 'budget:view'},
                ]]}
            elif action_b == 'reconcile':
                r = reconcile_stale_slots(max_age_hours=1.0)
                reply = f'已对账释放僵尸席位 {r.get("released_n")} 项。\n' + explain_zh()
                markup = {'inline_keyboard': [[
                    {'text': '重试等待队列', 'callback_data': 'budget:resume'},
                    {'text': '查看预算', 'callback_data': 'budget:view'},
                ]]}
            elif action_b == 'resume':
                r = resume_wait_queue(max_n=3)
                reply = (
                    f'已尝试恢复等待任务：启动 {len(r.get("started") or [])}，'
                    f'跳过 {len(r.get("skipped") or [])}。\n' + explain_zh()
                )
                markup = {'inline_keyboard': [[{'text': '查看预算', 'callback_data': 'budget:view'}]]}
            elif action_b.startswith('cancel:'):
                wid = action_b.split(':', 1)[1]
                from pathlib import Path
                import json as _json
                wpath = Path.home() / 'Veltrix-Workspace' / 'aos' / 'projects' / 'wait_queue.jsonl'
                changed = False
                if wpath.is_file():
                    rows = []
                    for line in wpath.read_text(encoding='utf-8').splitlines():
                        if not line.strip():
                            continue
                        try:
                            row = _json.loads(line)
                        except Exception:
                            rows.append(line)
                            continue
                        if row.get('id') == wid and row.get('status') == 'waiting':
                            row['status'] = 'cancelled'
                            row['cancelled_at'] = __import__('datetime').datetime.now(
                                __import__('datetime').timezone.utc).isoformat()
                            changed = True
                        rows.append(_json.dumps(row, ensure_ascii=False))
                    if changed:
                        wpath.write_text('\n'.join(rows) + '\n', encoding='utf-8')
                reply = f'已取消等待任务 {wid}' if changed else f'未找到等待任务 {wid}'
                markup = {'inline_keyboard': [[{'text': '查看等待队列', 'callback_data': 'budget:queue'}]]}
            else:
                br = handle_nl('查看预算') or {}
                reply = br.get('reply') or '未知预算操作'
                markup = br.get('markup')
            answer_callback(token, cq_id, 'OK')
            send(token, int(chat_id), reply, reply_markup=markup)
        except Exception as exc:  # noqa: BLE001
            answer_callback(token, cq_id, '失败')
            send(token, int(chat_id), '预算操作失败：%s' % str(exc)[:200])
        return

    parsed = aos_approval.parse_callback(data)
    if not parsed:
        answer_callback(token, cq_id, '无效按钮')
        return
    actor = 'tg:%s' % (from_user.get('id') or chat_id)
    result = aos_approval.dispatch_callback(parsed['action'], parsed['ticket'], actor=actor)
    answer_callback(token, cq_id, '已处理' if result.get('ok') else (result.get('error') or '失败')[:40])
    text = result.get('text') or result.get('reply') or format_result(
        'approve' if parsed['action'] != 'detail' else 'approvals', result)
    # 详情保留原按钮；终态去掉按钮防重复点
    markup = None
    if parsed['action'] == 'detail' and result.get('ok'):
        try:
            t = aos_approval.load_ticket(parsed['ticket'])
            if t.get('ok'):
                markup = aos_approval.inline_keyboard(t)
        except Exception:
            markup = None
    send(token, int(chat_id), text, reply_markup=markup)


def handle_update(token: str, cfg: dict, upd: dict) -> None:
    # 按钮回调优先
    if upd.get('callback_query'):
        handle_callback_query(token, cfg, upd['callback_query'])
        return

    msg = upd.get('message') or upd.get('edited_message') or {}
    chat = msg.get('chat') or {}
    chat_id = chat.get('id')
    text = msg.get('text') or msg.get('caption') or ''
    voice_meta = None
    if chat_id is None:
        return

    allowed = set(int(x) for x in cfg.get('allowed_chat_ids') or [])

    # 夜莺：语音/音频 → 转写 → 回显 → 再按文本意图处理
    if not (text or '').strip():
        try:
            import aos_nexus_voice as voice
            extracted = voice.extract_voice(msg)
        except Exception:
            extracted = None
        if extracted:
            if int(chat_id) not in allowed:
                send(token, chat_id, '未授权聊天。请先在本机 pair 后发送 /pair <码>')
                return
            send(token, chat_id, '正在识别语音…')
            try:
                tr = voice.transcribe_telegram_voice(token, extracted['obj'])
            except Exception as exc:  # noqa: BLE001
                send(token, chat_id, '语音识别失败：%s' % str(exc)[:200])
                return
            if not tr.get('ok'):
                send(token, chat_id, '语音识别失败：%s\n%s' % (
                    tr.get('error') or 'unknown',
                    tr.get('hint') or tr.get('detail') or '',
                ))
                return
            text = (tr.get('text') or '').strip()
            stt_raw = text
            try:
                from aos_liberty_semantic import repair_voice_text
                from aos_liberty_dialog import context_blob
                ctx = ''
                try:
                    ctx = context_blob(chat_id)
                except Exception:
                    pass
                repaired = repair_voice_text(text, ctx=ctx)
                if repaired.get('changed'):
                    text = repaired.get('repaired') or text
                voice_repair = repaired
            except Exception:
                voice_repair = None
                try:
                    from aos_liberty_nl import normalize_lexicon
                    text = normalize_lexicon(text)
                except Exception:
                    pass
            voice_meta = {
                'backend': tr.get('backend'),
                'duration': tr.get('duration'),
                'kind': extracted.get('kind'),
                'low_confidence': bool(tr.get('low_confidence')),
                'confidence': tr.get('confidence'),
                'stt_raw': stt_raw,
                'repair': voice_repair,
            }
            conf_hint = ''
            if voice_meta.get('low_confidence') or (voice_repair or {}).get('needs_confirm'):
                conf_hint = '\n⚠️ 识别/纠错置信度偏低，高风险操作请打字确认后再执行。'
            repair_hint = ''
            if (voice_repair or {}).get('changed'):
                repair_hint = '\n（语义纠错：%s → %s）' % (stt_raw[:80], text[:80])
            send(token, chat_id, '识别结果：%s\n（来源：语音 · %s）%s\n若不准确请直接打字纠正。%s' % (
                text, voice_meta.get('backend') or 'stt', repair_hint, conf_hint))
            if not text:
                send(token, chat_id, '识别结果为空，请再说一次或改发文字。')
                return

    # OMNIVERSE：图片 / 文件接收（无文字时也可入库）
    if not (text or '').strip():
        try:
            from aos_omniverse_media import extract_media, ingest_telegram_media
            if extract_media(msg):
                if int(chat_id) not in allowed:
                    send(token, chat_id, '未授权聊天。请先在本机 pair 后发送 /pair <码>')
                    return
                send(token, chat_id, '正在接收文件…')
                ing = ingest_telegram_media(token, msg)
                send(token, chat_id, ing.get('reply') or ing.get('error') or '接收失败')
                return
        except Exception as exc:  # noqa: BLE001
            send(token, chat_id, '媒体处理失败：%s' % str(exc)[:200])
            return
        # 无文字且无语音/媒体：忽略贴纸等
        return

    # 有 caption 的图片/文件：先入库再按 caption 走 NL
    try:
        from aos_omniverse_media import extract_media, ingest_telegram_media
        if extract_media(msg) and int(chat_id) in allowed:
            ing = ingest_telegram_media(token, msg)
            if ing.get('ok'):
                send(token, chat_id, ing.get('reply') or '已存档')
    except Exception:
        pass

    action, body = parse_command(text)

    if action == 'pair':
        code = (body.get('code') or '').strip()
        expected = PAIR_FILE.read_text(encoding='utf-8').strip() if PAIR_FILE.is_file() else ''
        ok = bool(expected) and len(code) == len(expected) and secrets.compare_digest(code, expected)
        if ok:
            if int(chat_id) not in allowed:
                allowed.add(int(chat_id))
                cfg['allowed_chat_ids'] = sorted(allowed)
                save_cfg(cfg)
            PAIR_FILE.unlink(missing_ok=True)
            send(token, chat_id, '已绑定 chat_id=%s。可用 /help' % chat_id)
        else:
            send(token, chat_id, '配对码无效或已过期。本机运行：python3 aos_telegram.py pair')
        return

    # /start /help：未绑定也给说明，避免只回「未授权」
    if action == 'help':
        if int(chat_id) not in allowed:
            send(token, chat_id, '尚未绑定。本机执行 python3 aos_telegram.py pair 后，向本 Bot 发送 /pair <六位码>\n\n' + help_text())
        else:
            send(token, chat_id, help_text())
        return

    if int(chat_id) not in allowed:
        send(token, chat_id, '未授权聊天。请先在本机 pair 后发送 /pair <码>')
        return

    # 语音触发的暂停/紧急停止：仍须文字 /stop confirm，防止误识别扩大权限
    if voice_meta and action == 'stop':
        send(token, chat_id,
             '出于安全，语音不会直接执行紧急停止。\n'
             '识别到的内容：%s\n请发送文字：/stop confirm' % text[:200])
        return

    try:
        # LIBERTY 菜单
        if action == 'menu':
            from aos_liberty_menu import main_menu
            send(token, chat_id, 'VELTRIX 指挥菜单', reply_markup=main_menu())
            return

        # 自由语言审批优先（批准/拒绝/暂缓/详情/待办），无需手输票号
        if action == 'nexus' or action in ('approve', 'reject', 'approvals'):
            import aos_approval
            if action == 'approvals':
                send(token, chat_id, aos_approval.pending_summary_text('prod'))
                return
            if action in ('approve', 'reject'):
                ticket = (body.get('ticket') or '').strip()
                if not ticket:
                    # 无票号：走 NL 绑定唯一待办
                    nl = aos_approval.handle_nl(
                        '批准' if action == 'approve' else '拒绝',
                        actor='tg:%s' % chat_id, channel='prod')
                    send(token, chat_id, (nl or {}).get('reply') or (nl or {}).get('error') or '失败')
                    return
                result = dispatch(action, body)
                out = format_result(action, result if isinstance(result, dict) else {'ok': True, 'raw': result})
                send(token, chat_id, out)
                return
            nl = aos_approval.handle_nl(text, actor='tg:%s' % chat_id, channel='prod')
            if nl is not None:
                send(token, chat_id, nl.get('reply') or nl.get('text') or nl.get('error') or str(nl)[:800])
                return

        if voice_meta and action == 'nexus':
            body = dict(body or {})
            body['source'] = 'telegram_voice'

        # LIBERTY：Nexus NL 带 chat 上下文（多轮）
        if action == 'nexus':
            from aos_nexus import handle_nl as nexus_nl
            from aos_liberty_dialog import append_turn, set_focus
            append_turn(chat_id, role='user', text=text)
            result = nexus_nl(
                body.get('text') or text,
                source='telegram_voice' if voice_meta else 'telegram',
                chat_id=chat_id,
            )
            intent = result.get('intent')
            set_focus(chat_id, last_intent=intent,
                      agents=(result.get('nl') or {}).get('slots', {}).get('agents'),
                      task_id=(result.get('result') or {}).get('goal_id') or (result.get('result') or {}).get('ticket_id'),
                      project_id=(result.get('result') or {}).get('project_id'))
            append_turn(chat_id, role='assistant', text=result.get('reply') or '', intent=intent)
            out = format_result('nexus', result if isinstance(result, dict) else {'ok': True, 'raw': result})
            markup = result.get('markup') if isinstance(result, dict) else None
            if isinstance(result, dict) and result.get('approval_required') and result.get('ticket_id'):
                try:
                    import aos_approval as _ap
                    t = _ap.load_ticket(result['ticket_id'])
                    if t.get('ok'):
                        out = _ap.format_message(t)
                        markup = _ap.inline_keyboard(t)
                except Exception:
                    pass
            send(token, chat_id, out, reply_markup=markup)
            return

        result = dispatch(action, body)
        out = format_result(action, result if isinstance(result, dict) else {'ok': True, 'raw': result})
        # goal 审批请求：附带四按钮
        markup = None
        if isinstance(result, dict) and result.get('approval_required') and result.get('ticket_id'):
            try:
                import aos_approval
                t = aos_approval.load_ticket(result['ticket_id'])
                if t.get('ok'):
                    out = aos_approval.format_message(t)
                    markup = aos_approval.inline_keyboard(t)
            except Exception:
                markup = None
        send(token, chat_id, out, reply_markup=markup)
    except Exception as exc:  # noqa: BLE001
        send(token, chat_id, '执行失败：%s' % str(exc)[:200])


def cmd_enable() -> None:
    ENABLE.parent.mkdir(parents=True, exist_ok=True)
    ENABLE.write_text(
        'enabled_at=%s\nnote=user authorized Telegram remote channel\n' % now(),
        encoding='utf-8',
    )
    cfg = load_cfg()
    save_cfg(cfg)
    print(json.dumps({'enabled': True, 'enable_file': str(ENABLE), 'cfg': str(CFG)}, ensure_ascii=False, indent=2))


def cmd_pair() -> None:
    if not enabled():
        raise SystemExit('先运行：python3 aos_telegram.py enable')
    code = '%06d' % (secrets.randbelow(1_000_000))
    PAIR_FILE.write_text(code + '\n', encoding='utf-8')
    PAIR_FILE.chmod(0o600)
    print(json.dumps({
        'pair_code': code,
        'instruction': '在 Telegram Bot 里发送：/pair %s' % code,
        'expires_note': '使用成功后自动删除',
    }, ensure_ascii=False, indent=2))


def cmd_set_token(token: str) -> None:
    token = token.strip()
    if ':' not in token:
        raise SystemExit('token 格式不对')
    TOKEN_FILE.write_text(token + '\n', encoding='utf-8')
    TOKEN_FILE.chmod(0o600)
    # verify
    me = api(token, 'getMe')
    print(json.dumps({'token_file': str(TOKEN_FILE), 'bot': me.get('username'), 'id': me.get('id')},
                     ensure_ascii=False, indent=2))


def cmd_poll(once: bool = False) -> None:
    if not enabled():
        raise SystemExit('未启用：缺少 %s（python3 aos_telegram.py enable）' % ENABLE)
    token = read_token()
    cfg = load_cfg()
    me = api(token, 'getMe')
    offset = 0
    import os
    pid = os.getpid()
    write_status({
        'at': now(), 'running': True, 'bot': me.get('username'),
        'allowed_chats': cfg.get('allowed_chat_ids'), 'mode': 'getUpdates',
        'pid': pid,
    })
    print(json.dumps({'polling': True, 'bot': me.get('username'), 'pid': pid}, ensure_ascii=False), flush=True)
    while True:
        try:
            updates = api(token, 'getUpdates', {
                'offset': offset, 'timeout': 25,
                'allowed_updates': ['message', 'callback_query'],
            }, timeout=35)
        except Exception as exc:  # noqa: BLE001
            write_status({'at': now(), 'running': True, 'error': str(exc)[:200], 'pid': pid, 'bot': me.get('username')})
            time.sleep(3)
            if once:
                raise
            continue
        cfg = load_cfg()
        for upd in updates:
            offset = max(offset, int(upd.get('update_id', 0)) + 1)
            try:
                handle_update(token, cfg, upd)
            except Exception as exc:  # noqa: BLE001
                sys.stderr.write('handle_update: %s\n' % exc)
        write_status({
            'at': now(), 'running': True, 'bot': me.get('username'),
            'offset': offset, 'allowed_chats': cfg.get('allowed_chat_ids'),
            'pid': pid, 'heartbeat': now(),
        })
        if once:
            break


def main(argv=None):
    p = argparse.ArgumentParser(description='AOS Telegram 远程通道')
    sub = p.add_subparsers(dest='action', required=True)
    sub.add_parser('enable', help='写入 ENABLE_TELEGRAM（用户已授权）')
    sub.add_parser('pair', help='生成本次配对码')
    t = sub.add_parser('set-token', help='写入 Bot token 并校验 getMe')
    t.add_argument('token')
    pl = sub.add_parser('poll', help='长轮询（前台）')
    pl.add_argument('--once', action='store_true')
    sub.add_parser('status', help='看 TELEGRAM-STATUS.json')
    a = p.parse_args(argv)

    if a.action == 'enable':
        cmd_enable()
        return
    if a.action == 'pair':
        cmd_pair()
        return
    if a.action == 'set-token':
        cmd_set_token(a.token)
        return
    if a.action == 'poll':
        cmd_poll(once=a.once)
        return
    if a.action == 'status':
        if STATUS.is_file():
            print(STATUS.read_text(encoding='utf-8'))
        else:
            print(json.dumps({'running': False}, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
