#!/usr/bin/env python3
"""CORTEX C8 · 数字技能生成与复用（隔离测试后进正式目录）。"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
SKILLS_STAGING = ROOT / 'aos' / 'cortex' / 'skills' / 'staging'
SKILLS_PROD = ROOT / 'aos' / 'cortex' / 'skills' / 'production'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def mint_skill(*, name: str, when: str, how: str, steps: list, deps: list,
               risk: str = 'low', budget: dict | None = None,
               acceptance: list | None = None) -> dict:
    sid = 'SK-' + uuid.uuid4().hex[:10]
    skill = {
        'schema': 'veltrix.cortex.skill/v1',
        'id': sid,
        'name': name,
        'when': when,
        'how': how,
        'steps': steps,
        'deps': deps,
        'risk': risk,
        'budget': budget or {'ai_calls': 5, 'minutes': 30},
        'acceptance': acceptance or ['deterministic_or_tested'],
        'version': 1,
        'status': 'staging',
        'at': now(),
    }
    _write(SKILLS_STAGING / f'{sid}.json', skill)
    return {'ok': True, 'skill': skill}


def test_and_promote(skill_id: str) -> dict:
    path = SKILLS_STAGING / f'{skill_id}.json'
    if not path.is_file():
        return {'ok': False, 'error': 'not_in_staging'}
    skill = json.loads(path.read_text(encoding='utf-8'))
    # isolation test: execute declared dry steps where possible
    passed = True
    evidence = []
    name = (skill.get('name') or '').lower()
    if 'anti-dupe' in name or '防重复' in name or 'antidu' in name:
        from aos_nexus_features import anti_duplication_gate
        g = anti_duplication_gate('veltrix-aos', 'Goal Engine')
        evidence.append(g)
        passed = g.get('decision') in ('reuse', 'repair_or_upgrade', 'review_existing', 'continue_planned')
    elif 'voice' in name or '语音' in name:
        from aos_nexus_voice import self_test
        t = self_test(quick=True)
        evidence.append(t)
        passed = bool(t.get('ok'))
    elif 'factory' in name or '软件工厂' in name:
        from aos_titan_factory import build_mini_software
        r = build_mini_software('SkillProbe', 'skill isolation probe')
        evidence.append({'ok': r.get('ok'), 'id': (r.get('run') or {}).get('id')})
        passed = bool(r.get('ok'))
    else:
        # minimal: ensure deps modules exist
        bridge = Path(__file__).resolve().parent
        for d in skill.get('deps') or []:
            if d.endswith('.py') and not (bridge / d).is_file():
                passed = False
                evidence.append({'missing': d})
        if not evidence:
            evidence.append({'ok': True, 'note': 'deps_present'})

    skill['test'] = {'passed': passed, 'evidence': evidence, 'at': now()}
    if passed:
        skill['status'] = 'production'
        skill['version'] = int(skill.get('version') or 1)
        _write(SKILLS_PROD / f'{skill_id}.json', skill)
        try:
            path.unlink()
        except OSError:
            pass
    else:
        skill['status'] = 'staging_failed'
        _write(path, skill)
    return {'ok': passed, 'skill': skill}


def find_skill(query: str) -> dict:
    q = (query or '').lower()
    hits = []
    for folder in (SKILLS_PROD, SKILLS_STAGING):
        if not folder.is_dir():
            continue
        for p in folder.glob('*.json'):
            try:
                s = json.loads(p.read_text(encoding='utf-8'))
            except (OSError, ValueError):
                continue
            blob = f"{s.get('name')} {s.get('when')} {s.get('how')}".lower()
            if any(tok in blob for tok in q.split() if len(tok) >= 2) or q in blob:
                hits.append(s)
    return {'ok': True, 'n': len(hits), 'skills': hits[:20]}


def seed_skills() -> dict:
    minted = []
    for kwargs in [
        dict(name='anti-dupe-check', when='新功能开发前', how='anti_duplication_gate',
             steps=['理解需求', '检索功能资产', '决策 reuse/repair/create'],
             deps=['aos_nexus_features.py'], risk='low'),
        dict(name='voice-command', when='Telegram 语音指令', how='aos_nexus_voice + nexus NL',
             steps=['下载', '转码', '识别', '回显', '执行'],
             deps=['aos_nexus_voice.py', 'aos_telegram.py'], risk='low'),
        dict(name='software-factory-mini', when='从零小软件', how='aos_titan_factory.build_mini_software',
             steps=['PRD', '架构', '实现', '测试', '文档'],
             deps=['aos_titan_factory.py'], risk='mid'),
    ]:
        r = mint_skill(**kwargs)
        p = test_and_promote(r['skill']['id'])
        minted.append({'id': r['skill']['id'], 'promoted': p.get('ok')})
    return {'ok': True, 'minted': minted}
