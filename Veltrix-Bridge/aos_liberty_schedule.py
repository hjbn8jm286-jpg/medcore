#!/usr/bin/env python3
"""VELTRIX LIBERTY · 主动汇报时刻表（自然语言可改，默认 Asia/Shanghai）。"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STATE = ROOT / 'aos' / 'liberty' / 'schedule.json'

DEFAULT = {
    'schema': 'veltrix.liberty.schedule/v1',
    'timezone': 'Asia/Shanghai',
    'morning': '08:00',
    'evening': '21:30',
    'weekly': {'weekday': 6, 'time': '20:00'},  # 0=Mon … 6=Sun
    'merge_task_done': True,
    'heartbeat_forbidden': True,
    'updated_at': None,
    'updated_by': 'default',
}


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def load() -> dict:
    if STATE.is_file():
        try:
            doc = json.loads(STATE.read_text(encoding='utf-8'))
            base = dict(DEFAULT)
            base.update(doc)
            if isinstance(doc.get('weekly'), dict):
                w = dict(DEFAULT['weekly'])
                w.update(doc['weekly'])
                base['weekly'] = w
            return base
        except (OSError, ValueError):
            pass
    return dict(DEFAULT)


def save(doc: dict) -> dict:
    STATE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    doc['updated_at'] = now()
    tmp = STATE.with_suffix('.tmp')
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(STATE)
    return doc


def _parse_hhmm(text: str) -> str | None:
    m = re.search(r'(\d{1,2})\s*[:：点]\s*(\d{1,2})?', text)
    if not m:
        m = re.search(r'(\d{1,2})\s*点\s*(\d{1,2})?\s*分?', text)
    if not m:
        return None
    h = int(m.group(1))
    minute = int(m.group(2) or 0)
    if h > 23 or minute > 59:
        return None
    return f'{h:02d}:{minute:02d}'


def parse_nl(text: str) -> dict | None:
    """从自然语言提取汇报时间调整；无法识别返回 None。"""
    t = (text or '').strip()
    if not t:
        return None
    if not re.search(r'(晨报|晚报|周报|战略报告|汇报|报告频率|几点|改成|改为|调整.*报)', t):
        return None
    doc = load()
    changed = []
    tz = None
    if re.search(r'(北京时间|上海|中国|CST|Asia/Shanghai)', t, re.I):
        tz = 'Asia/Shanghai'
    elif re.search(r'(UTC|格林威治)', t, re.I):
        tz = 'UTC'
    if tz:
        doc['timezone'] = tz
        changed.append(f'时区→{tz}')

    hhmm = _parse_hhmm(t)
    if hhmm:
        if '晨' in t or '早' in t:
            doc['morning'] = hhmm
            changed.append(f'晨报→{hhmm}')
        elif '晚' in t or '夜' in t:
            doc['evening'] = hhmm
            changed.append(f'晚报→{hhmm}')
        elif '周' in t or '战略' in t:
            doc.setdefault('weekly', {})['time'] = hhmm
            changed.append(f'周报→{hhmm}')
        else:
            # 模糊：若只说改时间且上下文不足，同时不乱改
            pass

    if re.search(r'周日|星期天|星期日', t):
        doc.setdefault('weekly', {})['weekday'] = 6
        changed.append('周报日→周日')
    elif re.search(r'周六|星期六', t):
        doc.setdefault('weekly', {})['weekday'] = 5
        changed.append('周报日→周六')

    if not changed:
        return None
    doc['updated_by'] = 'nl'
    save(doc)
    return {'ok': True, 'changed': changed, 'schedule': summary_dict(doc)}


def summary_dict(doc: dict | None = None) -> dict:
    d = doc or load()
    return {
        'timezone': d.get('timezone'),
        'morning': d.get('morning'),
        'evening': d.get('evening'),
        'weekly': d.get('weekly'),
        'merge_task_done': d.get('merge_task_done'),
    }


def summary_zh() -> str:
    d = load()
    w = d.get('weekly') or {}
    wd = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'][int(w.get('weekday') or 6) % 7]
    return (
        f"汇报时刻表（时区 {d.get('timezone')}）\n"
        f"· 晨报 {d.get('morning')}\n"
        f"· 晚报 {d.get('evening')}\n"
        f"· 战略/周报 {wd} {w.get('time')}\n"
        f"· 普通完成通知合并：{'是' if d.get('merge_task_done') else '否'}\n"
        f"· 禁止无意义心跳：{'是' if d.get('heartbeat_forbidden') else '否'}\n"
        f"可用自然语言修改，例如：「把晨报改成九点」「晚报改成 22:00 北京时间」。"
    )


def due_now(*, kind: str) -> bool:
    """供周期调度调用：当前本地时分是否命中 kind。"""
    d = load()
    try:
        from zoneinfo import ZoneInfo
        tz = ZoneInfo(d.get('timezone') or 'Asia/Shanghai')
        local = datetime.now(tz)
    except Exception:
        local = datetime.now()
    hhmm = f'{local.hour:02d}:{local.minute:02d}'
    if kind == 'morning':
        return hhmm == d.get('morning')
    if kind == 'evening':
        return hhmm == d.get('evening')
    if kind == 'weekly':
        w = d.get('weekly') or {}
        return local.weekday() == int(w.get('weekday') or 6) and hhmm == w.get('time')
    return False
