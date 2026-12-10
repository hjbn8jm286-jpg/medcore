#!/usr/bin/env python3
"""VITALIS V15 真实验收（长期观察周期如实标记未完成）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'vitalis' / f"ACCEPT-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
OBS = ROOT / 'aos' / 'vitalis' / 'observation.json'


def mark(name, ok, detail=None):
    return {'name': name, 'ok': bool(ok), 'detail': detail or {}}


def main():
    marks = []
    # 1 MATRIX baseline intact
    try:
        c = json.loads((ROOT / 'aos/receipts/matrix/MATRIX-REPORT.json').read_text())['counts']
        marks.append(mark('V15_matrix_110', c.get('pass_complete') == 110 and c.get('fail') == 0, c))
    except Exception as e:
        marks.append(mark('V15_matrix_110', False, {'error': str(e)}))

    import aos_vitalis
    boot = aos_vitalis.bootstrap()
    marks.append(mark('V0_bootstrap', boot.get('ok'), boot))

    st = aos_vitalis.status()
    marks.append(mark('V1_qi', bool(st.get('qi', {}).get('ok', True)), {'keys': list((st.get('qi') or {}).keys())[:8]}))
    marks.append(mark('V2_blood', bool(st.get('blood', {}).get('ok', True)), {'features': (st.get('blood') or {}).get('features_n')}))
    # 验收用轻量心跳（跳过完整 SENTINEL，避免长时间阻塞）；完整周期另测
    tick = aos_vitalis.tick(trigger='accept', run_sentinel=False)
    marks.append(mark('V3_heart_tick', tick.get('ok', True) is True, {'skipped': tick.get('skipped'), 'reason': tick.get('reason'), 'steps': list((tick.get('steps') or {}).keys())}))
    try:
        from aos_sentinel_cycle import load_state
        marks.append(mark('V3_sentinel_state_readable', isinstance(load_state(), dict), {}))
    except Exception as e:
        marks.append(mark('V3_sentinel_state_readable', False, {'error': str(e)[:120]}))

    from aos_vitalis_lung import research
    lung = research('VELTRIX aos_vitalis resource gate')
    marks.append(mark('V4_lung_local', bool(lung.get('ok') or lung.get('findings') is not None), {'n': len(lung.get('findings') or []), 'public_web': lung.get('public_web')}))

    from aos_vitalis_spleen import metabolize, reuse
    meta = metabolize('VITALIS accept: reusable test method for resource gate checks')
    marks.append(mark('V5_spleen_metabolize', meta.get('ok') is True or meta.get('error') == 'duplicate_blocked', meta))

    from aos_vitalis_liver import drain
    dr = drain(dry_run=False)
    marks.append(mark('V6_liver_drain', dr.get('ok'), {'actions': len(dr.get('actions') or [])}))

    from aos_vitalis_kidney import snapshot as kid, protect
    k = kid()
    marks.append(mark('V7_kidney', k.get('ok'), {'low_water': k.get('low_water')}))
    marks.append(mark('V7_protect', protect().get('ok'), {}))

    from aos_vitalis_spirit import top_suggestions
    sug = top_suggestions(3)
    marks.append(mark('V8_spirit', sug.get('ok'), {'n': len(sug.get('suggestions') or [])}))

    from aos_vitalis_guard import sense, heal_safe
    g = sense(quick=True)
    marks.append(mark('V9_guard', g.get('ok'), {'alerts': len(g.get('alerts') or []), 'matrix': g.get('matrix')}))
    marks.append(mark('V9_heal_safe', heal_safe().get('ok'), {}))

    from aos_vitalis_yinyang import decide
    yy = decide()
    marks.append(mark('V10_yinyang', yy.get('mode') in ('yang', 'yin', 'sleep'), yy))

    from aos_vitalis_create_loop import run as create_run
    cr = create_run(topic='VITALIS accept create loop probe', dry_run=True)
    marks.append(mark('V11_create_loop', cr.get('ok'), {'receipt': cr.get('receipt')}))
    # 真实协作一次（短主题）
    try:
        from aos_liberty_autonomy import request_collab
        col = request_collab(topic='VITALIS验收：跨AI知识共享探针', initiator='vitalis-accept')
        marks.append(mark('V15_collab_org', bool(col.get('ok')), {'sent': len(col.get('sent') or [])}))
    except Exception as e:
        marks.append(mark('V15_collab_org', False, {'error': str(e)[:160]}))

    from aos_vitalis_evolve import run as evo
    er = evo(promote=False)
    marks.append(mark('V12_evolve_no_self_lower', er.get('safety_lowered') is False,
                      {'ok': er.get('ok'), 'error': er.get('error')}))

    from aos_nexus import handle_nl
    # 前两句不触发重型 collab；第三句会真实发总线
    checks = [
        ('现在整个系统状态怎么样？', ('vitalis',)),
        ('有没有什么地方堵住了？', ('vitalis',)),
        ('你们自己商量下一步做什么。', ('vitalis',)),
    ]
    for phrase, intents in checks:
        r = handle_nl(phrase, source='vitalis-accept', chat_id='vitalis-accept')
        marks.append(mark(f'V13_nl:{phrase[:12]}', bool(r.get('reply')) and r.get('intent') in intents,
                          {'intent': r.get('intent'), 'reply_len': len(r.get('reply') or '')}))

    from aos_vitalis_vitals import collect
    vt = collect()
    # 禁止把虚构指数当作 metrics 值输出（forbidden 列表本身可含这些词）
    metrics = vt.get('metrics') or {}
    bad = any(k in metrics for k in ('vitality_percent', 'life_force_index', 'iq_score'))
    bad = bad or any(
        isinstance(metrics.get(k), (int, float)) and k in ('vitality_percent', 'life_force_index')
        for k in metrics
    )
    marks.append(mark('V14_vitals_no_fake_index', vt.get('ok') and not bad,
                      {'unknown_n': len(vt.get('unknown') or []), 'forbidden_listed': vt.get('forbidden')}))

    # 跨 AI 知识：circulate + fetch
    from aos_vitalis_blood import circulate, fetch_for_task
    cir = circulate(content={'lesson': 'vitalis accept knowledge share', 'ok': True}, verify_note='accept')
    fet = fetch_for_task('vitalis accept knowledge share')
    marks.append(mark('V15_cross_ai_knowledge', cir.get('ok') and fet.get('ok'), {}))

    # 紧急停止边界：不调用真实 emergency_stop，只检查 API 存在
    try:
        import aos_control
        marks.append(mark('V15_emergency_api', hasattr(aos_control, 'emergency_stop') and hasattr(aos_control, 'resume'), {}))
    except Exception as e:
        marks.append(mark('V15_emergency_api', False, {'error': str(e)}))

    # 长期观察：启动记账，不得提前宣告通过
    obs = {
        'schema': 'veltrix.vitalis.observation/v1',
        'started_at': datetime.now(timezone.utc).isoformat(),
        'hours_24': {'required_hours': 24, 'elapsed_hours': 0, 'status': 'IN_PROGRESS', 'pass': False},
        'days_7': {'required_days': 7, 'elapsed_days': 0, 'status': 'IN_PROGRESS', 'pass': False},
        'note': '长期测试不得提前宣告通过；本回执仅标记观察已启动',
    }
    if OBS.is_file():
        try:
            prev = json.loads(OBS.read_text(encoding='utf-8'))
            obs['started_at'] = prev.get('started_at') or obs['started_at']
            # compute elapsed
            start = datetime.fromisoformat(obs['started_at'].replace('Z', '+00:00'))
            elapsed_h = (datetime.now(timezone.utc) - start).total_seconds() / 3600.0
            obs['hours_24']['elapsed_hours'] = round(elapsed_h, 2)
            obs['days_7']['elapsed_days'] = round(elapsed_h / 24.0, 2)
            if elapsed_h >= 24:
                obs['hours_24']['status'] = 'READY_FOR_REVIEW'
            if elapsed_h >= 24 * 7:
                obs['days_7']['status'] = 'READY_FOR_REVIEW'
        except Exception:
            pass
    OBS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OBS.write_text(json.dumps(obs, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    marks.append(mark('V15_obs_24h', False, obs['hours_24']))  # 明示未通过
    marks.append(mark('V15_obs_7d', False, obs['days_7']))
    marks.append(mark('V15_obs_ledger_written', OBS.is_file(), {'path': str(OBS), 'started_at': obs.get('started_at')}))

    # 全量 MATRIX 重攻：基线完整则记录 DEFERRED（与 LIBERTY L8 一致）
    marks.append(mark('V15_matrix_full_reattack', False, {
        'status': 'DEFERRED_BASELINE_INTACT',
        'note': '完整重跑耗时长；当前 MATRIX-REPORT 仍为 110/110。需要时可显式触发 aos_matrix.run_matrix',
    }))

    report = {
        'schema': 'veltrix.vitalis.accept/v1',
        'at': datetime.now(timezone.utc).isoformat(),
        'passed': sum(1 for x in marks if x['ok']),
        'failed': sum(1 for x in marks if not x['ok']),
        'n': len(marks),
        'marks': marks,
        'observation': obs,
        'note': '失败项含诚实未完成的长期观察与延迟的全量 MATRIX 重攻',
    }
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print('ACCEPT', OUT)
    for x in marks:
        print(('PASS' if x['ok'] else 'FAIL'), x['name'])
    print(f"{report['passed']}/{report['n']}")
    return report


if __name__ == '__main__':
    r = main()
    # 长期观察故意 FAIL，退出码用「关键路径失败」判断
    critical = [m for m in r['marks'] if not m['ok'] and not m['name'].startswith('V15_obs_') and m['name'] != 'V15_matrix_full_reattack']
    raise SystemExit(1 if critical else 0)
