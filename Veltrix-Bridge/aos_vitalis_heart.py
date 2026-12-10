#!/usr/bin/env python3
"""VITALIS V3 · 心：循环中枢 tick（事件+周期；复用 sentinel/goal/freedom/qi）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
STATE = ROOT / 'aos' / 'vitalis' / 'heart.json'
EVENTS = ROOT / 'aos' / 'vitalis' / 'events.jsonl'
DEDUP = ROOT / 'aos' / 'vitalis' / 'event_dedup.json'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(path)


def _dedup_ok(key: str, ttl_sec: int = 300) -> bool:
    d = {}
    if DEDUP.is_file():
        try:
            d = json.loads(DEDUP.read_text(encoding='utf-8'))
        except Exception:
            d = {}
    last = d.get(key)
    if last:
        try:
            prev = datetime.fromisoformat(last.replace('Z', '+00:00'))
            if (datetime.now(timezone.utc) - prev).total_seconds() < ttl_sec:
                return False
        except ValueError:
            pass
    d[key] = now()
    if len(d) > 500:
        d = dict(list(d.items())[-300:])
    _write(DEDUP, d)
    return True


def emit_event(kind: str, payload: dict | None = None, *, force: bool = False) -> dict:
    """重要事件触发；强制去重，禁止无限循环。"""
    key = f'{kind}:{(payload or {}).get("id") or (payload or {}).get("topic") or kind}'
    if not force and not _dedup_ok(key):
        return {'ok': True, 'deduped': True, 'kind': kind}
    entry = {'at': now(), 'kind': kind, 'payload': payload or {}}
    EVENTS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with EVENTS.open('a', encoding='utf-8') as f:
        f.write(json.dumps(entry, ensure_ascii=False) + '\n')
    return {'ok': True, 'queued': True, 'kind': kind}


def tick(*, trigger: str = 'manual', run_sentinel: bool = True) -> dict:
    """一次心跳：气门禁 → 自由度 → 阴阳 →（可选）SENTINEL 周期。"""
    cycle = {'at': now(), 'trigger': trigger, 'steps': {}}
    try:
        from aos_vitalis_qi import allocate, snapshot as qi_snap
        qi = qi_snap()
        alloc = allocate()
        cycle['steps']['qi'] = {'allow': alloc.get('allow'), 'level': (qi.get('pressure') or {}).get('level')}
        if not alloc.get('allow') and trigger != 'user':
            cycle['skipped'] = True
            cycle['reason'] = 'qi_gate'
            _write(STATE, cycle)
            return {'ok': True, **cycle}
    except Exception as e:
        cycle['steps']['qi_error'] = str(e)[:120]

    try:
        from aos_liberty_freedom import get_level, allow, caps
        cycle['steps']['freedom'] = {'level': get_level(), 'caps': caps()}
        if get_level() == 'F0' or caps().get('paused'):
            cycle['skipped'] = True
            cycle['reason'] = 'freedom_F0'
            _write(STATE, cycle)
            return {'ok': True, **cycle}
    except Exception as e:
        cycle['steps']['freedom_error'] = str(e)[:120]

    try:
        from aos_vitalis_yinyang import decide
        yy = decide()
        cycle['steps']['yinyang'] = yy
        if yy.get('mode') == 'sleep' and trigger != 'user':
            cycle['skipped'] = True
            cycle['reason'] = 'yin_sleep'
            _write(STATE, cycle)
            return {'ok': True, **cycle}
    except Exception as e:
        cycle['steps']['yinyang_error'] = str(e)[:120]

    if run_sentinel:
        try:
            from aos_sentinel_cycle import run_cycle
            # 阴模式：仅观察/建议；阳模式：沿用当前 sentinel mode
            mode_hint = (cycle.get('steps') or {}).get('yinyang', {}).get('mode')
            if mode_hint == 'yin':
                from aos_sentinel_cycle import set_mode, load_state
                prev = (load_state() or {}).get('mode')
                set_mode('suggest')
                r = run_cycle(trigger=f'vitalis:{trigger}')
                if prev and prev != 'suggest':
                    set_mode(prev)
            else:
                r = run_cycle(trigger=f'vitalis:{trigger}')
            cycle['steps']['sentinel'] = {
                'ok': r.get('ok'), 'skipped': r.get('skipped'),
                'executed': len(r.get('executed') or []),
                'idle': r.get('idle'), 'reason': r.get('reason'),
            }
        except Exception as e:
            cycle['steps']['sentinel_error'] = str(e)[:160]

    # 肝：阻塞疏导（轻量）
    try:
        from aos_vitalis_liver import drain
        cycle['steps']['liver'] = drain(dry_run=False)
    except Exception as e:
        cycle['steps']['liver_error'] = str(e)[:120]

    # 卫：快速体检
    try:
        from aos_vitalis_guard import sense
        cycle['steps']['guard'] = sense(quick=True)
    except Exception as e:
        cycle['steps']['guard_error'] = str(e)[:120]

    cycle['ok'] = True
    _write(STATE, cycle)
    emit_event('heart_tick', {'trigger': trigger, 'reason': cycle.get('reason')})
    return cycle


def summary_zh() -> str:
    if STATE.is_file():
        try:
            st = json.loads(STATE.read_text(encoding='utf-8'))
            return (
                '【循环】心系统\n'
                f"· 最近心跳：{(st.get('at') or '')[:19]}\n"
                f"· 触发：{st.get('trigger')}\n"
                f"· 跳过：{st.get('skipped')} {st.get('reason') or ''}\n"
                f"· SENTINEL：{(st.get('steps') or {}).get('sentinel')}"
            )
        except Exception:
            pass
    return '【循环】心系统\n· 尚无心跳记录（可说「跑一轮生命循环」）'
