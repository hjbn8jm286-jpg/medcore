#!/usr/bin/env python3
"""VELTRIX LIBERTY 综合验收（真实调用，不冒充）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'liberty' / f"SUITE-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"


def mark(name: str, ok: bool, detail: dict | None = None) -> dict:
    return {'name': name, 'ok': bool(ok), 'detail': detail or {}}


def main() -> dict:
    marks = []

    # L0 baseline
    l0s = sorted((ROOT / 'aos' / 'receipts' / 'liberty').glob('liberty-l0-*.json'))
    matrix = {}
    try:
        matrix = json.loads((ROOT / 'aos' / 'receipts' / 'matrix' / 'MATRIX-REPORT.json').read_text())
    except Exception as e:
        matrix = {'error': str(e)}
    c = (matrix.get('counts') or {})
    marks.append(mark('L0_matrix_110', c.get('pass_complete') == 110 and c.get('fail') == 0, c))
    marks.append(mark('L0_freeze_receipt', bool(l0s), {'latest': str(l0s[-1]) if l0s else None}))

    # L1 NL 50/50（复用上一报告或现跑）
    from aos_liberty_accept_nl import main as nl_main
    nl = nl_main()
    marks.append(mark('L1_nl_50', nl.get('failed') == 0 and nl.get('passed', 0) >= 50,
                      {'passed': nl.get('passed'), 'n': nl.get('n')}))

    # L2 dialog 多轮
    from aos_liberty_dialog import append_turn, set_focus, load, resolve_followup_refs
    cid = 'accept-dialog'
    p = ROOT / 'aos' / 'liberty' / 'dialog' / f'chat-{cid}.json'
    if p.is_file():
        p.unlink()
    append_turn(cid, role='user', text='Cursor 在干什么？', intent='ai_status')
    set_focus(cid, agents=['cursor'], last_intent='ai_status', task_id='demo-task')
    append_turn(cid, role='assistant', text='Cursor 当前有待读消息。', intent='ai_status')
    expanded = resolve_followup_refs('让 Codex 接手。', cid)
    doc = load(cid)
    marks.append(mark('L2_dialog_persist', len(doc.get('turns') or []) >= 2 and 'Codex' in expanded,
                      {'expanded': expanded[:200], 'turns': len(doc.get('turns') or [])}))

    # L2 voice probe（真实 STT；失败如实记录）
    try:
        from aos_nexus_voice import self_test, stt_backend_probe
        probe = stt_backend_probe()
        st = self_test(quick=True)
        marks.append(mark('L2_voice_backend', bool(probe.get('ffmpeg') and probe.get('speech_recognition')), probe))
        marks.append(mark('L2_voice_stt', bool(st.get('ok')), st))
    except Exception as e:
        marks.append(mark('L2_voice_backend', False, {'error': str(e)[:200]}))
        marks.append(mark('L2_voice_stt', False, {'error': str(e)[:200]}))

    # L2 lexicon
    from aos_liberty_nl import normalize_lexicon
    lex = normalize_lexicon('请让 curser 和 deep seek 看 medcore')
    marks.append(mark('L2_lexicon', 'Cursor' in lex and 'DeepSeek' in lex and 'MedCore' in lex, {'out': lex}))

    # L3 reports
    from aos_liberty_report import render
    depths = {}
    for d in ('minimal', 'normal', 'deep', 'strategy'):
        r = render(d)
        depths[d] = bool(r.get('reply')) and 'task_id=' not in (r.get('reply') or '')
    marks.append(mark('L3_report_depths', all(depths.values()), depths))

    from aos_liberty_menu import main_menu, parse_callback, handle_callback
    mm = main_menu()
    cb = handle_callback(parse_callback('lb:menu:overview'), chat_id='accept-menu')
    marks.append(mark('L3_menu', bool(mm.get('inline_keyboard')) and cb.get('ok'),
                      {'keys': len(mm.get('inline_keyboard') or []), 'overview_ok': cb.get('ok')}))

    # L4 schedule
    from aos_liberty_schedule import parse_nl, summary_zh, load as sched_load, save as sched_save
    before = sched_load()
    sr = parse_nl('把晨报改成 09:15 北京时间')
    after = sched_load()
    marks.append(mark('L4_schedule_nl', bool(sr and sr.get('ok') and after.get('morning') == '09:15'),
                      {'sr': sr, 'summary': summary_zh()[:200]}))
    # restore morning default for ops comfort
    before['morning'] = before.get('morning') or '08:00'
    sched_save(before)

    # L4 briefs (真实生成，telegram 可能因环境未发)
    from aos_sentinel_report import morning_brief, evening_brief, weekly_brief
    mb, eb, wb = morning_brief(), evening_brief(), weekly_brief()
    marks.append(mark('L4_briefs', all(x.get('ok') for x in (mb, eb, wb)),
                      {'morning': mb.get('ok'), 'evening': eb.get('ok'), 'weekly': wb.get('ok'),
                       'tg_m': mb.get('telegram'), 'tg_e': eb.get('telegram')}))

    # L5/L7 freedom
    from aos_liberty_freedom import set_level, get_level, pause_all, resume, allow, caps
    set_level('F5', by='accept')
    marks.append(mark('L7_default_F5', get_level() == 'F5', {'level': get_level(), 'caps': caps()}))
    pause_all(by='accept')
    marks.append(mark('L7_pause_F0', get_level() == 'F0' and not allow('explore').get('ok'),
                      {'level': get_level()}))
    resume(by='accept')
    set_level('F5', by='accept')
    marks.append(mark('L7_resume_F5', get_level() == 'F5' and allow('collab').get('ok'),
                      {'level': get_level()}))

    # L5/L6 autonomy
    from aos_liberty_autonomy import preflight, request_collab, start_explore, discover_and_propose
    pf = preflight('veltrix-aos', topic='liberty accept probe unique xyz')
    marks.append(mark('L5_preflight', pf.get('ok') is True, {'blocked': pf.get('blocked')}))
    col = request_collab(topic='LIBERTY验收：请基于真实状态给出三点建议', initiator='accept')
    marks.append(mark('L5_collab_bus', bool(col.get('ok')), {'sent': len(col.get('sent') or [])}))
    ex = start_explore(topic='LIBERTY验收：工作流优化隔离实验', by='accept', budget_units=1)
    marks.append(mark('L6_explore_register', bool(ex.get('ok')), {'id': ex.get('explore_id')}))
    disc = discover_and_propose()
    marks.append(mark('L5_discover', bool(disc.get('ok')), {'n': disc.get('findings_n')}))

    # mixed EN/ZH via classify
    from aos_liberty_nl import classify
    mix = classify('帮 Cursor fix the MedCore architecture 一下', chat_id=None, prefer_ai=False)
    marks.append(mark('L1_mixed_zh_en', mix.get('intent') in ('titan', 'goal', 'handoff'), mix))

    # multi-turn handle_nl
    from aos_nexus import handle_nl
    r1 = handle_nl('Cursor 在干什么？', source='accept', chat_id='accept-mt')
    r2 = handle_nl('让 Codex 接手。', source='accept', chat_id='accept-mt')
    marks.append(mark('L2_multiturn_nl', bool(r1.get('reply')) and bool(r2.get('reply')),
                      {'i1': r1.get('intent'), 'i2': r2.get('intent')}))

    report = {
        'schema': 'veltrix.liberty.accept/v1',
        'at': datetime.now(timezone.utc).isoformat(),
        'passed': sum(1 for m in marks if m['ok']),
        'failed': sum(1 for m in marks if not m['ok']),
        'n': len(marks),
        'marks': marks,
        'note': '失败项如实记录；Telegram 送达依赖本机 bot token 与已绑定 chat',
    }
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print('SUITE', OUT)
    for m in marks:
        print(('PASS' if m['ok'] else 'FAIL'), m['name'])
    print(f"{report['passed']}/{report['n']}")
    return report


if __name__ == '__main__':
    r = main()
    raise SystemExit(0 if r['failed'] == 0 else 1)
