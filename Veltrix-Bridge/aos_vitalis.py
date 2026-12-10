#!/usr/bin/env python3
"""VELTRIX VITALIS · 全域气血循环入口（薄编排层，禁止重复建设底层引擎）。"""
from __future__ import annotations

import json
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
RECEIPTS = ROOT / 'aos' / 'receipts' / 'vitalis'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def status() -> dict:
    from aos_vitalis_qi import snapshot as qi
    from aos_vitalis_blood import snapshot as blood
    from aos_vitalis_guard import sense
    from aos_vitalis_yinyang import decide
    from aos_vitalis_vitals import collect
    from aos_vitalis_kidney import snapshot as kidney
    return {
        'schema': 'veltrix.vitalis.status/v1',
        'at': now(),
        'qi': qi(),
        'blood': blood(),
        'guard': sense(quick=True),
        'yinyang': decide(),
        'kidney': kidney(),
        'vitals': collect(),
    }


def tick(**kwargs) -> dict:
    from aos_vitalis_heart import tick as heart_tick
    return heart_tick(**kwargs)


def report(depth: str = 'normal') -> dict:
    from aos_vitalis_report import render
    return render(depth=depth)


def handle_nl(text: str, *, source: str = 'local') -> dict:
    from aos_vitalis_report import answer_nl
    r = answer_nl(text)
    if r is not None:
        return {'ok': True, 'intent': r.get('intent') or 'vitalis', 'source': source,
                'reply': r.get('reply'), 'result': r, 'at': now()}
    t = (text or '').strip()
    import re
    if re.search(r'(跑一轮|生命循环|vitalis\s*tick|气血循环)', t, re.I):
        c = tick(trigger='user', run_sentinel=True)
        return {'ok': True, 'intent': 'vitalis_tick', 'reply': f"生命循环完成：skipped={c.get('skipped')} reason={c.get('reason')}\n步骤：{list((c.get('steps') or {}).keys())}",
                'result': c, 'at': now()}
    if re.search(r'(创造闭环|开始创造)', t):
        from aos_vitalis_create_loop import run as create_run
        cr = create_run()
        return {'ok': True, 'intent': 'vitalis_create', 'reply': f"创造闭环：idle={cr.get('idle')} receipt={cr.get('receipt')}",
                'result': cr, 'at': now()}
    if re.search(r'(自我优化|受控进化)', t):
        from aos_vitalis_evolve import run as evo
        er = evo(promote=False)
        return {'ok': True, 'intent': 'vitalis_evolve', 'reply': f"进化周期：ok={er.get('ok')}（不会自降安全策略）",
                'result': er, 'at': now()}
    if re.search(r'(外部研究|查一下文档|研究一下)', t):
        from aos_vitalis_lung import research
        topic = re.sub(r'^(外部研究|查一下文档|研究一下)[:：\s]*', '', t).strip() or t
        lr = research(topic)
        return {'ok': True, 'intent': 'vitalis_lung', 'reply': f"肺系统检索完成 findings={len(lr.get('findings') or [])}（公开Web默认关闭）",
                'result': lr, 'at': now()}
    return {'ok': False, 'intent': 'vitalis_unknown', 'reply': None}


def bootstrap() -> dict:
    RECEIPTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    (ROOT / 'aos' / 'vitalis').mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        from aos_nexus_features import upsert
        for name, desc, mod in [
            ('VITALIS Qi', '气循环资源视图', 'aos_vitalis_qi.py'),
            ('VITALIS Blood', '血循环知识流动', 'aos_vitalis_blood.py'),
            ('VITALIS Heart', '循环中枢', 'aos_vitalis_heart.py'),
            ('VITALIS Report', '生命状态中文报告', 'aos_vitalis_report.py'),
        ]:
            upsert('veltrix-aos', name=name, description=desc, module=mod,
                   files=[mod], status='implemented', requirement_source='VITALIS')
    except Exception:
        pass
    st = status()
    path = RECEIPTS / f"bootstrap-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    path.write_text(json.dumps({'at': now(), 'ok': True, 'vitals': st.get('vitals')}, ensure_ascii=False, indent=2) + '\n')
    return {'ok': True, 'receipt': str(path), 'yinyang': st.get('yinyang')}


if __name__ == '__main__':
    cmd = (sys.argv[1] if len(sys.argv) > 1 else 'status').strip()
    if cmd == 'status':
        print(json.dumps(status(), ensure_ascii=False, indent=2, default=str)[:8000])
    elif cmd == 'tick':
        print(json.dumps(tick(trigger='cli'), ensure_ascii=False, indent=2, default=str)[:4000])
    elif cmd == 'report':
        print(report().get('reply'))
    elif cmd == 'bootstrap':
        print(json.dumps(bootstrap(), ensure_ascii=False, indent=2))
    elif cmd == 'nl' and len(sys.argv) > 2:
        print(json.dumps(handle_nl(' '.join(sys.argv[2:])), ensure_ascii=False, indent=2, default=str))
    else:
        print(json.dumps({'ok': False, 'usage': 'status|tick|report|bootstrap|nl <text>'}, indent=2))
