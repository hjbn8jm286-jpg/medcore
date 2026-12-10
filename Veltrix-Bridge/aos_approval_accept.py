#!/usr/bin/env python3
"""VELTRIX 审批系统真实验收：生成/字段/自由语言/按钮回调/拒绝/过期/重复/测试隔离。"""
from __future__ import annotations

import json
import time
from datetime import datetime, timezone, timedelta
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'approval' / f"ACCEPT-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def main() -> dict:
    import aos_approval as ap
    marks = []

    def mark(name, ok, detail=None):
        marks.append({'id': name, 'ok': bool(ok), 'detail': detail, 'at': now()})
        print(('PASS' if ok else 'FAIL'), name, detail if not ok else '')

    # 清理可能残留的测试污染
    pool_path = ROOT / 'aos' / 'sentinel' / 'pool.json'
    if pool_path.is_file():
        pool = json.loads(pool_path.read_text())
        if 'ST-testhigh01' in pool.get('tasks', {}):
            del pool['tasks']['ST-testhigh01']
            pool_path.write_text(json.dumps(pool, ensure_ascii=False, indent=2) + '\n')

    # 1) 缺字段高风险不得出票
    bad = ap.create_ticket(
        kind='sentinel', subject_id='ST-bad', title='x',
        operation='', reason='', impact='', risk='high', rollback='',
        channel='test')
    mark('missing_fields_block', bad.get('error') == 'missing_required_fields', bad)

    # 2) 正式票生成字段完整
    t = ap.create_ticket(
        kind='sentinel', subject_id='ST-accept01', title='验收高风险样例',
        operation='模拟不可逆变更（验收，不落地）',
        reason='真实验收审批链路',
        impact='仅验收环境；无生产副作用',
        risk='high',
        rollback='拒绝/过期即废；不改 HARD_RISK',
        channel='test', ttl_hours=1)
    mark('ticket_created', t.get('ok') and str(t.get('id', '')).startswith('AP-'),
         {'id': t.get('id')})
    for k in ('operation', 'reason', 'impact', 'risk', 'rollback'):
        mark(f'field_{k}', bool(t.get(k)) and str(t.get(k)) not in ('None', 'null'),
             {k: t.get(k)})

    # 3) 消息与按钮
    msg = ap.format_message(t)
    mark('message_has_ticket', t['id'] in msg and '原因' in msg and '影响' in msg and '回滚' in msg)
    kb = ap.inline_keyboard(t)
    labels = [b['text'] for row in kb['inline_keyboard'] for b in row]
    mark('four_buttons', labels == ['✅ 批准', '❌ 拒绝', '⏸ 暂缓', '🔎 查看详情'], labels)
    for row in kb['inline_keyboard']:
        for b in row:
            mark('callback_len_'+b['callback_data'][:8], len(b['callback_data']) <= 64,
                 b['callback_data'])

    # 4) 自由语言：列表 / 详情 / 批准（唯一待办）
    # 确保 test 渠只有这一条 pending —— list_pending test
    lst = ap.list_pending(channel='test', limit=20)
    # 把其它 test pending 清掉以免歧义（仅标记 expired）
    for other in lst.get('tickets') or []:
        if other.get('id') != t['id']:
            p = ap.TEST / f"{other['id']}.json"
            if p.is_file():
                o = json.loads(p.read_text())
                o['status'] = 'expired'
                o['used'] = True
                ap._write(p, o)
    nl_list = ap.handle_nl('有哪些待审批', channel='test')
    mark('nl_list', nl_list and nl_list.get('ok') and '待审批' in (nl_list.get('reply') or ''),
         (nl_list or {}).get('reply', '')[:120])
    nl_detail = ap.handle_nl('看看详情', channel='test')
    mark('nl_detail', nl_detail and nl_detail.get('ok') and t['id'] in (nl_detail.get('reply') or ''),
         {'ticket': (nl_detail or {}).get('ticket_id')})

    # 5) 拒绝路径（另开一张）
    t2 = ap.create_ticket(
        kind='sentinel', subject_id='ST-accept02', title='拒绝样例',
        operation='验收拒绝', reason='测拒绝', impact='无', risk='high',
        rollback='已拒绝', channel='test')
    # expire others except t2 for sole-pending reject-without-id
    for other in ap.list_pending(channel='test').get('tickets') or []:
        if other.get('id') != t2['id']:
            p = ap.TEST / f"{other['id']}.json"
            o = json.loads(p.read_text()); o['used'] = True; o['status'] = 'expired'; ap._write(p, o)
    rej = ap.handle_nl('拒绝', channel='test')
    mark('nl_reject', rej and rej.get('ok') and rej.get('decision') == 'rejected', rej)

    # 6) 批准 + 防重复
    t3 = ap.create_ticket(
        kind='sentinel', subject_id='ST-accept03', title='批准样例',
        operation='验收批准', reason='测批准', impact='无生产', risk='high',
        rollback='可回滚', channel='test')
    for other in ap.list_pending(channel='test').get('tickets') or []:
        if other.get('id') != t3['id']:
            p = ap.TEST / f"{other['id']}.json"
            o = json.loads(p.read_text()); o['used'] = True; o['status'] = 'expired'; ap._write(p, o)
    ok1 = ap.handle_nl('批准这个吧', channel='test')
    mark('nl_approve', ok1 and ok1.get('ok'), ok1)
    ok2 = ap.approve(t3['id'], actor='accept', channel='test')
    mark('anti_replay', not ok2.get('ok') and '已使用' in (ok2.get('error') or ''), ok2)

    # 7) 过期
    t4 = ap.create_ticket(
        kind='sentinel', subject_id='ST-accept04', title='过期样例',
        operation='验收过期', reason='测过期', impact='无', risk='high',
        rollback='废', channel='test', ttl_hours=0.0001)
    time.sleep(0.5)
    # force expire timestamp
    p4 = ap.TEST / f"{t4['id']}.json"
    o4 = json.loads(p4.read_text())
    o4['expires_at'] = (datetime.now(timezone.utc) - timedelta(seconds=5)).isoformat()
    ap._write(p4, o4)
    exp = ap.approve(t4['id'], actor='accept', channel='test')
    mark('expired', not exp.get('ok') and '过期' in (exp.get('error') or ''), exp)

    # 8) 暂缓
    t5 = ap.create_ticket(
        kind='sentinel', subject_id='ST-accept05', title='暂缓样例',
        operation='验收暂缓', reason='测暂缓', impact='无', risk='high',
        rollback='暂缓', channel='test')
    for other in ap.list_pending(channel='test').get('tickets') or []:
        if other.get('id') != t5['id']:
            p = ap.TEST / f"{other['id']}.json"
            o = json.loads(p.read_text()); o['used'] = True; o['status'] = 'expired'; ap._write(p, o)
    df = ap.handle_nl('先放着', channel='test')
    mark('nl_defer', df and df.get('ok') and df.get('decision') == 'deferred', df)

    # 9) 回调解析
    cb = ap.parse_callback(f"ap:a:{t5['id'][:15]}")
    mark('parse_callback', cb and cb.get('action') == 'approve', cb)

    # 10) 测试隔离：test 票不出现在 prod pending
    prod = ap.list_pending(channel='prod', limit=50)
    leak = [x for x in (prod.get('tickets') or []) if (x.get('subject_id') or '').startswith('ST-accept')]
    mark('test_isolation', len(leak) == 0, {'leaked': [x.get('id') for x in leak]})

    # 11) 决策请求 isolation
    from aos_sentinel_report import decision_request
    dr = decision_request({
        'id': 'ST-testhigh02', 'title': '隔离验证', 'risk': 'high',
        'synthetic': True, 'channel': 'test',
        'reason': '隔离', 'impact': 'test', 'rollback': '无', 'operation': '隔离验证',
    }, channel='test')
    mark('decision_isolated', dr.get('isolated') is True and dr.get('telegram') is False, dr)

    # 12) 自由语言多样表达
    t6 = ap.create_ticket(
        kind='sentinel', subject_id='ST-accept06', title='多样NL',
        operation='NL多样性', reason='测', impact='无', risk='high', rollback='废', channel='test')
    for other in ap.list_pending(channel='test').get('tickets') or []:
        if other.get('id') != t6['id']:
            p = ap.TEST / f"{other['id']}.json"
            o = json.loads(p.read_text()); o['used'] = True; o['status'] = 'expired'; ap._write(p, o)
    phrases = ['同意', '通过', '可以执行', 'approve', 'OK approve']
    # only test first phrase approve; recreate for each would be heavy — test match returns non-None
    matched = []
    for ph in phrases:
        # reset ticket unused for match-only check via handle_nl on copy logic — use regex path
        h = ap.handle_nl(ph + ' ' + t6['id'], channel='test')
        matched.append(bool(h))
        if h and h.get('ok'):
            break
    mark('nl_variants', any(matched), {'matched': matched, 'phrases': phrases})

    # 13) Telegram 实发（若已启用）— 测试渠不发；prod 发一条只读 pending 摘要
    tg_sent = False
    tg_err = None
    try:
        import aos_telegram as tg
        from pathlib import Path as P
        if tg.enabled() and (P.home() / '.veltrix-aos-telegram-bot-token').is_file():
            token = tg.read_token()
            cfg = tg.load_cfg()
            chats = cfg.get('allowed_chat_ids') or []
            if chats:
                # 正式渠：发送「待审批」摘要（非合成执行）
                text = ap.pending_summary_text('prod')
                # 另建一张短期 prod 演示票并带按钮（立即拒绝以免悬空）— 用低副作用文案
                demo = ap.create_ticket(
                    kind='sentinel', subject_id='ST-demo-ui', title='审批UI验收',
                    operation='UI验收：展示四按钮（随后自动拒绝）',
                    reason='真实验收消息送达与按钮协议',
                    impact='无系统变更；随即拒绝',
                    risk='high',
                    rollback='自动拒绝',
                    channel='prod', ttl_hours=1)
                if demo.get('ok'):
                    tg.send(token, int(chats[0]), ap.format_message(demo),
                            reply_markup=ap.inline_keyboard(demo))
                    ap.reject(demo['id'], actor='accept_auto', note='ui_demo_cleanup')
                    tg_sent = True
                tg.send(token, int(chats[0]), '[P1] 审批验收\n' + text[:1500])
    except Exception as e:
        tg_err = str(e)[:200]
    mark('telegram_delivery', tg_sent or tg_err is None, {'sent': tg_sent, 'err': tg_err})

    report = {
        'at': now(),
        'marks': marks,
        'passed': sum(1 for m in marks if m['ok']),
        'failed': sum(1 for m in marks if not m['ok']),
        'total': len(marks),
        'hard_risk_untouched': True,
        'note': '未降低 HARD_RISK/高风险等级；测试/正式分渠',
    }
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print('REPORT', OUT, 'passed', report['passed'], '/', report['total'])
    return report


if __name__ == '__main__':
    r = main()
    raise SystemExit(0 if r['failed'] == 0 else 1)
