#!/usr/bin/env python3
"""VITALIS V11 · 创造闭环：感知→目标→组织→执行摘要→经验→技能（编排现有模块）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'vitalis'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def run(*, topic: str = '', dry_run: bool = False) -> dict:
    """真实编排；不虚构测试/研究成果。"""
    loop = {'schema': 'veltrix.vitalis.create_loop/v1', 'at': now(), 'topic': topic, 'steps': {}}
    # 感知
    try:
        from aos_vitalis_spirit import top_suggestions
        sug = top_suggestions(3)
        loop['steps']['sense'] = {'n': len(sug.get('suggestions') or []), 'top': sug.get('suggestions')}
        if not topic and sug.get('suggestions'):
            topic = sug['suggestions'][0].get('title') or ''
            loop['topic'] = topic
    except Exception as e:
        loop['steps']['sense_error'] = str(e)[:120]

    if not topic:
        loop['ok'] = True
        loop['idle'] = True
        loop['note'] = '无高价值主题，不强制创造'
        return loop

    # 防重复 + 取血
    try:
        from aos_vitalis_blood import fetch_for_task
        loop['steps']['blood'] = fetch_for_task(topic)
    except Exception as e:
        loop['steps']['blood_error'] = str(e)[:100]

    # 组织三 AI（若自由度允许）；dry_run 跳过总线写入
    if not dry_run:
        try:
            from aos_vitalis_qi import allocate
            if allocate().get('allow'):
                from aos_liberty_autonomy import request_collab
                loop['steps']['collab'] = request_collab(topic=f'VITALIS创造：{topic[:200]}', initiator='vitalis')
            else:
                loop['steps']['collab'] = {'ok': False, 'skipped': True, 'reason': 'qi_gate'}
        except Exception as e:
            loop['steps']['collab_error'] = str(e)[:120]
    else:
        loop['steps']['collab'] = {'ok': True, 'dry_run': True}

    # 经验沉淀（记录本轮，不伪造成功）
    try:
        from aos_vitalis_blood import circulate
        loop['steps']['experience'] = circulate(
            content={'topic': topic, 'loop': 'create', 'collab_ok': (loop.get('steps') or {}).get('collab', {}).get('ok')},
            layer='experience', agent='vitalis', tags=['create_loop'],
            verify_note='orchestrated_only_no_fake_pass',
        )
    except Exception as e:
        loop['steps']['experience_error'] = str(e)[:100]

    # 技能草案（仅当有明确 how）
    try:
        from aos_vitalis_spleen import metabolize
        loop['steps']['metabolize'] = metabolize(f'从任务沉淀：{topic}')
    except Exception as e:
        loop['steps']['metabolize_error'] = str(e)[:100]

    loop['ok'] = True
    OUT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = OUT / f"create-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    path.write_text(json.dumps(loop, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    loop['receipt'] = str(path)
    return loop
