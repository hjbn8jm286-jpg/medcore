#!/usr/bin/env python3
"""VELTRIX AOS 远程指挥入口（本机回环）。

- 仅绑定 127.0.0.1，禁止公网暴露。
- 需要本地 token（~/.veltrix-aos-remote-token），不落日志明文。
- 复用 aos_command_center / aos_control / aos_modes / flow。
- Telegram：用户授权后由 aos_telegram.py 出站长轮询；不开放本机公网入站。
"""
from __future__ import annotations

import argparse
import hashlib
import hmac
import json
import secrets
import sys
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path.home() / 'Veltrix-Workspace'
TOKEN_FILE = Path.home() / '.veltrix-aos-remote-token'
STATUS = ROOT / 'aos' / 'remote' / 'STATUS.json'
TG_ENABLE = ROOT / 'aos' / 'control' / 'ENABLE_TELEGRAM'
TG_BOT_TOKEN = Path.home() / '.veltrix-aos-telegram-bot-token'
TG_STATUS = ROOT / 'aos' / 'remote' / 'TELEGRAM-STATUS.json'


def now():
    return datetime.now(timezone.utc).isoformat()


def ensure_token() -> str:
    if TOKEN_FILE.is_file():
        return TOKEN_FILE.read_text(encoding='utf-8').strip()
    token = secrets.token_urlsafe(24)
    TOKEN_FILE.write_text(token + '\n', encoding='utf-8')
    TOKEN_FILE.chmod(0o600)
    return token


def check_token(provided: str) -> bool:
    expected = ensure_token()
    return hmac.compare_digest(provided or '', expected)


def handle_command(action: str, body: dict) -> dict:
    if action == 'overview':
        import aos_command_center
        payload = aos_command_center.build()
        aos_command_center.save(payload)
        return {'ok': True, 'overview': payload['overview']}
    if action == 'status':
        import aos_control
        return {'ok': True, 'status': aos_control.status()}
    if action in ('goal', 'select'):
        # 统一 Goal Engine：select 默认走 goal；legacy_modes=1 可退回仅选模式
        if action == 'select' and body.get('legacy_modes'):
            import aos_modes
            objective = (body.get('objective') or '').strip()
            if not objective:
                return {'ok': False, 'error': '缺少 objective'}
            decision = aos_modes.select_mode(
                objective,
                prefer=body.get('prefer'),
                priority=body.get('priority') or 'normal',
                risk=body.get('risk') or 'low',
                needs_review=bool(body.get('needs_review')),
                multi_node=bool(body.get('multi_node')),
                unattended=bool(body.get('unattended')),
            )
            path = aos_modes.save_decision(decision)
            flow = None
            if body.get('enqueue'):
                flow = aos_modes.enqueue_flow(objective, decision, int(body.get('priority_n') or 5))
            return {'ok': True, 'decision': decision, 'saved': str(path), 'flow': flow}
        import aos_goal
        objective = (body.get('objective') or body.get('text') or '').strip()
        if not objective:
            return {'ok': False, 'error': '缺少 objective'}
        return aos_goal.submit(
            objective,
            enqueue=bool(body.get('enqueue', True)),
            auto_run=bool(body.get('auto_run', True)),
            project_id=(body.get('project_id') or body.get('project') or None),
        )
    if action == 'approve':
        import aos_goal
        import aos_approval
        ticket = (body.get('ticket') or body.get('code') or '').strip()
        if not ticket:
            # 自由语言：唯一待办可省略票号
            nl = aos_approval.handle_nl('批准', actor='remote', channel='prod')
            return nl or {'ok': False, 'error': '缺少 ticket 且无唯一待办'}
        # 统一走 aos_goal.approve（内部优先统一仓；sentinel 票亦由 aos_approval 消费）
        loaded = aos_approval.load_ticket(ticket)
        if loaded.get('ok') and loaded.get('kind') == 'sentinel':
            return aos_approval.approve(loaded['id'], actor='remote',
                                       note=body.get('note') or 'remote approve')
        return aos_goal.approve(ticket, note=body.get('note') or 'remote approve')
    if action == 'reject':
        import aos_goal
        import aos_approval
        ticket = (body.get('ticket') or body.get('code') or '').strip()
        if not ticket:
            nl = aos_approval.handle_nl('拒绝', actor='remote', channel='prod')
            return nl or {'ok': False, 'error': '缺少 ticket 且无唯一待办'}
        if ticket.upper().startswith('AP-') or ticket.startswith('AP-'):
            return aos_approval.reject(ticket, actor='remote', note=body.get('note') or 'remote reject')
        return aos_goal.reject(ticket, note=body.get('note') or 'remote reject')
    if action in ('approvals', 'pending'):
        import aos_approval
        ch = (body.get('channel') or 'prod').strip() or 'prod'
        return {'ok': True, 'text': aos_approval.pending_summary_text(ch),
                **aos_approval.list_pending(channel=ch)}
    if action == 'goal-status':
        import aos_goal
        return {'ok': True, 'goal': aos_goal.status(body.get('id'))}
    if action == 'projects':
        import aos_projects
        return {
            'ok': True,
            'projects': aos_projects.list_projects(),
            'alloc': aos_projects.allocate_slots(),
        }
    if action in ('rd', 'rd-cycle'):
        import aos_rd
        return aos_rd.run_cycle(
            project_id=(body.get('project_id') or body.get('project') or 'veltrix'),
            item_id=body.get('item') or body.get('item_id'),
        )
    if action == 'rd-backlog':
        import aos_rd
        return {'ok': True, 'backlog': aos_rd.refresh_backlog(body.get('project_id') or body.get('project') or 'veltrix')}
    if action == 'rd-cycles':
        import aos_rd
        return {'ok': True, 'cycles': aos_rd.list_cycles()}
    if action == 'rd-approve-merge':
        import aos_rd
        return aos_rd.approve_merge(
            (body.get('id') or body.get('cycle_id') or '').strip(),
            note=body.get('note') or 'remote approve',
            by=body.get('by') or 'user',
        )
    if action in ('media', 'media-prepare'):
        import aos_media
        topic = (body.get('topic') or body.get('objective') or body.get('text') or '').strip()
        if not topic:
            return {'ok': False, 'error': '缺少 topic'}
        return aos_media.prepare_bundle(topic, product=body.get('product') or 'MedCore')
    if action == 'media-review':
        import aos_media
        return aos_media.internal_review((body.get('id') or body.get('campaign_id') or '').strip())
    if action == 'media-publish-request':
        import aos_media
        return aos_media.request_publish(
            (body.get('id') or body.get('campaign_id') or '').strip(),
            action=body.get('publish_action') or 'public_publish',
            note=body.get('note') or '',
        )
    if action == 'media-publish-approve':
        import aos_media
        return aos_media.approve_publish((body.get('ticket') or '').strip(), note=body.get('note') or '')
    if action == 'media-feedback':
        import aos_media
        return {'ok': True, **aos_media.classify_feedback(body.get('text') or '')}
    if action == 'media-ops':
        import aos_media
        return {'ok': True, 'ops': aos_media.analyze_ops(body.get('product') or 'MedCore')}
    if action == 'media-auto-enable':
        import aos_media
        return aos_media.enable_auto_publish(
            note=body.get('note') or 'remote/user authorized auto-publish',
            by=body.get('by') or 'user',
        )
    if action == 'media-auto-disable':
        import aos_media
        return aos_media.disable_auto_publish(note=body.get('note') or '')
    if action == 'media-auto-status':
        import aos_media
        return {'ok': True, 'enabled': aos_media.auto_publish_enabled()}
    if action in ('evolve', 'evolve-cycle'):
        import aos_evolve
        return aos_evolve.run_cycle()
    if action == 'evolve-list':
        import aos_evolve
        return {'ok': True, 'proposals': aos_evolve.list_proposals()}
    if action == 'evolve-promote':
        import aos_evolve
        return aos_evolve.approve_promote((body.get('id') or '').strip(), note=body.get('note') or 'remote promote')
    if action == 'evolve-rollback':
        import aos_evolve
        return aos_evolve.rollback((body.get('id') or '').strip(), note=body.get('note') or 'remote rollback')
    if action == 'evolve-stop':
        import aos_evolve
        return aos_evolve.stop(body.get('note') or 'remote stop')
    if action == 'evolve-resume':
        import aos_evolve
        return aos_evolve.resume(body.get('note') or 'remote resume')
    if action in ('x-status', 'x-verify'):
        import aos_x
        if action == 'x-status':
            return {'ok': True, 'x': aos_x.credentials_status()}
        return aos_x.verify_bearer()
    if action == 'x-post':
        import aos_x
        text = (body.get('text') or body.get('objective') or '').strip()
        if not text:
            return {'ok': False, 'error': '缺少 text'}
        return aos_x.post_tweet(text, dry_run=bool(body.get('dry_run')))
    if action in ('longrun', 'scorecard', 'metrics'):
        import aos_longrun
        card = aos_longrun.scorecard()
        report = aos_longrun.render_report(card)
        return {
            'ok': True,
            'scores': {k: v.get('productivity_score') for k, v in card['windows'].items()},
            'primary_long': card['windows']['long']['primary'],
            'nightwalk': card['nightwalk'],
            'report': str(report),
            'policy': card['policy'],
        }
    if action == 'stop':
        if not body.get('confirm'):
            return {'ok': False, 'error': '紧急停止需要 confirm=true'}
        import aos_control
        return {'ok': True, 'result': aos_control.emergency_stop(body.get('reason') or 'remote')}
    if action == 'resume':
        if not body.get('confirm'):
            return {'ok': False, 'error': '恢复需要 confirm=true'}
        import aos_control
        return {'ok': True, 'result': aos_control.resume(body.get('reason') or 'remote')}
    if action in ('nexus', 'nl'):
        import aos_nexus
        text = (body.get('text') or body.get('objective') or body.get('message') or '').strip()
        if not text:
            return {'ok': False, 'error': '缺少 text'}
        return aos_nexus.handle_nl(text, source=body.get('source') or 'remote')
    if action in ('titan', 'titan-plan'):
        import aos_titan
        text = (body.get('text') or body.get('objective') or '').strip()
        if not text:
            return aos_titan.bootstrap()
        return aos_titan.handle_complex(text, source=body.get('source') or 'remote')
    if action == 'titan-factory':
        import aos_titan_factory
        return aos_titan_factory.build_mini_software(
            (body.get('name') or 'TitanNotes').strip(),
            (body.get('vision') or body.get('text') or 'mini software').strip(),
        )
    if action in ('cortex', 'cortex-nl'):
        import aos_cortex
        text = (body.get('text') or body.get('objective') or '').strip()
        if not text:
            return aos_cortex.bootstrap()
        return aos_cortex.handle_nl(text, source=body.get('source') or 'remote')
    if action == 'cortex-bootstrap':
        import aos_cortex
        return aos_cortex.bootstrap()
    if action in ('sentinel', 'sentinel-nl'):
        import aos_sentinel
        text = (body.get('text') or body.get('objective') or '').strip()
        if not text:
            return aos_sentinel.bootstrap()
        return aos_sentinel.handle_nl(text, source=body.get('source') or 'remote')
    if action == 'sentinel-cycle':
        import aos_sentinel_cycle
        return aos_sentinel_cycle.run_cycle(trigger=body.get('trigger') or 'remote')
    if action == 'sentinel-mode':
        import aos_sentinel_cycle
        return aos_sentinel_cycle.set_mode((body.get('mode') or 'suggest').strip())
    if action == 'sentinel-pause':
        import aos_sentinel_cycle
        return aos_sentinel_cycle.pause(body.get('reason') or 'remote')
    if action == 'sentinel-resume':
        import aos_sentinel_cycle
        return aos_sentinel_cycle.resume(body.get('reason') or 'remote')
    if action in ('matrix', 'matrix-run'):
        import aos_matrix
        return {
            'ok': True,
            'note': '全量 MATRIX 成本高；默认返回最近报告摘要。传 run=1 才重跑。',
            **(
                {'report': aos_matrix.run_matrix()}
                if body.get('run') in (1, True, '1', 'true')
                else {'latest': str((__import__('pathlib').Path.home() / 'Veltrix-Workspace/aos/receipts/matrix/MATRIX-REPORT.md'))}
            ),
        }
    if action in ('voice-probe', 'nexus-voice'):
        import aos_nexus_voice
        return {'ok': True, 'voice': aos_nexus_voice.stt_backend_probe()}
    if action == 'voice-test':
        import aos_nexus_voice
        return aos_nexus_voice.self_test(quick=bool(body.get('quick')))
    if action == 'workbench':
        import aos_nexus
        return aos_nexus.workbench()
    if action == 'nexus-bootstrap':
        import aos_nexus
        return aos_nexus.bootstrap()
    if action == 'nexus-handoff':
        import aos_nexus_handoff
        return aos_nexus_handoff.create_pack(
            from_agent=(body.get('from') or 'cursor'),
            to_agent=(body.get('to') or 'codex'),
            project_id=(body.get('project_id') or 'veltrix-aos'),
            user_request=body.get('text') or body.get('user_request') or 'handoff',
            goal=body.get('goal') or 'task handoff',
            done=body.get('done') or [],
            remaining=body.get('remaining') or [],
            cwd=body.get('cwd'),
            task_id=body.get('task_id'),
        )
    if action == 'nexus-bus':
        import aos_nexus_bus
        op = (body.get('op') or 'receive').lower()
        if op == 'send':
            return aos_nexus_bus.send(
                body.get('sender') or 'system',
                body.get('receiver') or 'cursor',
                body.get('type') or 'query',
                body.get('content') or '',
                project_id=body.get('project_id'),
                task_id=body.get('task_id'),
            )
        return aos_nexus_bus.receive(body.get('agent') or 'cursor', limit=int(body.get('limit') or 20),
                                     ack=bool(body.get('ack')))
    if action == 'channels':
        tg_enabled = TG_ENABLE.is_file()
        tg_token = TG_BOT_TOKEN.is_file()
        tg_running = False
        tg_bot = None
        tg_pid = None
        if TG_STATUS.is_file():
            try:
                st = json.loads(TG_STATUS.read_text(encoding='utf-8'))
                tg_bot = st.get('bot')
                tg_pid = st.get('pid')
                claimed = bool(st.get('running'))
                alive = False
                if tg_pid:
                    try:
                        import os
                        os.kill(int(tg_pid), 0)
                        alive = True
                    except OSError:
                        alive = False
                tg_running = claimed and (alive if tg_pid else True)
            except Exception:  # noqa: BLE001
                tg_running = False
        if not tg_enabled:
            tg = {'status': 'pending_user_auth', 'note': '未写 ENABLE_TELEGRAM'}
        elif not tg_token:
            tg = {'status': 'need_bot_token', 'note': '写入 ~/.veltrix-aos-telegram-bot-token 后 poll'}
        elif tg_running:
            tg = {'status': 'polling', 'note': 'aos_telegram.py poll 运行中', 'bot': tg_bot, 'pid': tg_pid}
        else:
            tg = {'status': 'enabled_idle', 'note': '已授权；launchctl start local.veltrix.aos-telegram 或 python3 aos_telegram.py poll', 'bot': tg_bot}
        return {
            'ok': True,
            'channels': {
                'loopback_http': {'bound': '127.0.0.1', 'status': 'available'},
                'swiftui_aos': {'status': 'available'},
                'grok_bot_gui': {'status': 'handoff', 'note': 'grok_ui.py 非官方 GUI'},
                'telegram': tg,
                'public_web': {'status': 'forbidden_default', 'note': '默认禁止公网暴露'},
            },
        }
    return {'ok': False, 'error': '未知动作：' + action}


class Handler(BaseHTTPRequestHandler):
    server_version = 'VeltrixAOSRemote/0.1'

    def log_message(self, fmt, *args):
        # 不打印 Authorization
        sys.stderr.write('%s - %s\n' % (self.address_string(), fmt % args))

    def _auth(self) -> bool:
        auth = self.headers.get('Authorization') or ''
        token = ''
        if auth.lower().startswith('bearer '):
            token = auth[7:].strip()
        return check_token(token)

    def _read_json(self):
        length = int(self.headers.get('Content-Length') or 0)
        if length <= 0:
            return {}
        if length > 64 * 1024:
            raise ValueError('body too large')
        raw = self.rfile.read(length)
        return json.loads(raw.decode('utf-8'))

    def _send(self, code, obj):
        data = json.dumps(obj, ensure_ascii=False).encode('utf-8')
        self.send_response(code)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = urlparse(self.path).path
        if path == '/health':
            self._send(200, {'ok': True, 'at': now(), 'bind': '127.0.0.1'})
            return
        if not self._auth():
            self._send(401, {'ok': False, 'error': 'unauthorized'})
            return
        if path == '/overview':
            self._send(200, handle_command('overview', {}))
        elif path == '/status':
            self._send(200, handle_command('status', {}))
        elif path == '/channels':
            self._send(200, handle_command('channels', {}))
        else:
            self._send(404, {'ok': False, 'error': 'not found'})

    def do_POST(self):
        if not self._auth():
            self._send(401, {'ok': False, 'error': 'unauthorized'})
            return
        path = urlparse(self.path).path
        try:
            body = self._read_json()
        except Exception as exc:  # noqa: BLE001
            self._send(400, {'ok': False, 'error': str(exc)[:160]})
            return
        action = path.strip('/').split('/')[-1]
        result = handle_command(action, body)
        self._send(200 if result.get('ok') else 400, result)


def serve(port: int = 18765):
    ensure_token()
    # 强制回环
    httpd = ThreadingHTTPServer(('127.0.0.1', port), Handler)
    STATUS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    STATUS.write_text(json.dumps({
        'at': now(), 'host': '127.0.0.1', 'port': port,
        'token_file': str(TOKEN_FILE),
        'note': '本机 HTTP；Telegram 见 aos_telegram.py（出站轮询）',
    }, ensure_ascii=False, indent=2), encoding='utf-8')
    print(json.dumps({'listening': '127.0.0.1:%d' % port, 'token_file': str(TOKEN_FILE)},
                     ensure_ascii=False))
    httpd.serve_forever()


def main(argv=None):
    parser = argparse.ArgumentParser(description='AOS 远程指挥（本机回环）')
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('token-init', help='生成/显示 token 文件路径（不打印 token）')
    s = sub.add_parser('serve', help='启动 127.0.0.1 HTTP')
    s.add_argument('--port', type=int, default=18765)
    c = sub.add_parser('call', help='CLI 直调（同鉴权语义）')
    c.add_argument('cmd', choices=['overview', 'status', 'channels', 'select', 'stop', 'resume'])
    c.add_argument('--objective', default='')
    c.add_argument('--enqueue', action='store_true')
    c.add_argument('--confirm', action='store_true')
    c.add_argument('--reason', default='cli')
    a = parser.parse_args(argv)
    if a.action == 'token-init':
        ensure_token()
        print(json.dumps({'token_file': str(TOKEN_FILE), 'exists': TOKEN_FILE.is_file()},
                         ensure_ascii=False, indent=2))
        return
    if a.action == 'serve':
        serve(a.port)
        return
    if a.action == 'call':
        body = {
            'objective': a.objective, 'enqueue': a.enqueue,
            'confirm': a.confirm, 'reason': a.reason,
        }
        print(json.dumps(handle_command(a.cmd, body), ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
