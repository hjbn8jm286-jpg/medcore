#!/usr/bin/env python3
"""VELTRIX OMNIVERSE · 数字生态控制入口（薄编排；核验实装，不把规划当完成）。"""
from __future__ import annotations

import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
RECEIPTS = ROOT / 'aos' / 'receipts' / 'omniverse'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def inventory() -> dict:
    """O0：核验实装状态。"""
    bridge = Path(__file__).resolve().parent
    checks = {}
    for name, paths in {
        'LIBERTY': ['aos_liberty_nl.py', 'aos_liberty_dialog.py'],
        'VITALIS': ['aos_vitalis.py', 'aos_vitalis_heart.py'],
        'PARADOX': ['aos_paradox.py', 'aos_paradox_worlds.py'],
        'TELEGRAM': ['aos_telegram.py', 'aos_nexus_voice.py'],
        'MATRIX_REPORT': [str(ROOT / 'aos/receipts/matrix/MATRIX-REPORT.json')],
    }.items():
        ok = all(Path(p).is_file() if p.startswith('/') else (bridge / p).is_file() for p in paths)
        checks[name] = {'present': ok, 'paths': paths}
    try:
        c = json.loads((ROOT / 'aos/receipts/matrix/MATRIX-REPORT.json').read_text())['counts']
        checks['MATRIX'] = {'pass_complete': c.get('pass_complete'), 'paths_total': c.get('paths_total')}
    except Exception as e:
        checks['MATRIX'] = {'error': str(e)[:80]}
    gaps = [
        'iPhone/iPad 真实设备接入（需签名与真机）',
        '视觉模型图片理解',
        'Playwright 浏览器自动化',
        '公网安全隧道（当前仅私网/环回网关）',
    ]
    return {
        'schema': 'veltrix.omniverse.inventory/v1',
        'at': now(),
        'modules': checks,
        'gaps': gaps,
        'note': '规划文档≠已完成；下列 gaps 诚实列出',
    }


def report() -> dict:
    from aos_omniverse_universe import summary_zh as u
    from aos_omniverse_graph import summary_zh as g
    from aos_omniverse_gateway import status as gw
    from aos_omniverse_web import adapters
    lines = [
        '【OMNIVERSE 数字生态】',
        u(),
        g(),
        f"【网关】设备 {gw().get('devices_n')} · 主机在线={ (gw().get('host') or {}).get('online') }",
        '【Web】' + ', '.join(
            f"{a['id']}={a['status']}" for a in (adapters().get('adapters') or [])
        ),
    ]
    inv = inventory()
    bits = []
    for k, v in (inv.get('modules') or {}).items():
        if k == 'MATRIX_REPORT':
            continue
        if not isinstance(v, dict):
            continue
        if 'present' in v:
            bits.append(f"{k}={'OK' if v.get('present') else 'MISS'}")
        elif 'pass_complete' in v:
            bits.append(f"{k}={v.get('pass_complete')}/{v.get('paths_total')}")
    lines.append('【继承核验】' + ', '.join(bits))
    return {'ok': True, 'reply': '\n\n'.join(lines), 'inventory': inv, 'at': now()}


def cross_goal(text: str) -> dict:
    """O13：跨宇宙目标 — 统一任务身份，委托 goal/paradox/web，不裂成无关任务。"""
    import uuid
    tid = 'OM-' + uuid.uuid4().hex[:10]
    plan = {
        'id': tid, 'goal': text[:800], 'at': now(),
        'universes_touched': [],
        'steps': [],
    }
    # 粗路由
    if re.search(r'(网站|网页|文档|notion|打开.*(链接|网页|网站)|https?://)', text, re.I):
        plan['universes_touched'].append('U3')
        from aos_omniverse_web import research, open_url
        murl = re.search(r'(https?://\S+|[\w.-]+\.[a-z]{2,}/\S*)', text, re.I)
        if murl and re.search(r'(打开|访问)', text):
            plan['steps'].append({'web_open': open_url(murl.group(1))})
        else:
            plan['steps'].append({'web': research(text[:200])})
    if re.search(r'(windows|ubuntu|节点|虚机|macos)', text, re.I):
        plan['universes_touched'].append('U1')
        from aos_omniverse_computer import node_status
        plan['steps'].append({'nodes': node_status()})
    if re.search(r'(修复|开发|架构|三个.?ai)', text, re.I):
        plan['universes_touched'].append('U6')
        try:
            from aos_goal import submit
            plan['steps'].append({'goal_submit': submit(text[:500], source='omniverse')})
        except Exception as e:
            try:
                from aos_nexus import handle_nl
                plan['steps'].append({'nexus': handle_nl(text, source='omniverse')})
            except Exception as e2:
                plan['steps'].append({'error': str(e)[:80] + '/' + str(e2)[:80]})
    if re.search(r'(ipad|iphone|发到|通知)', text, re.I):
        plan['universes_touched'].append('U4')
        plan['steps'].append({'notify': '结果将经 Telegram/网关回传；真机 App 待设备验收'})
    if not plan['universes_touched']:
        plan['universes_touched'] = ['U6', 'U5']
        from aos_nexus import handle_nl
        plan['steps'].append({'nexus': handle_nl(text, source='omniverse')})
    RECEIPTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = RECEIPTS / f'goal-{tid}.json'
    path.write_text(json.dumps(plan, ensure_ascii=False, indent=2, default=str) + '\n', encoding='utf-8')
    return {'ok': True, 'task_id': tid, 'plan': plan, 'receipt': str(path)}


def handle_nl(text: str, *, source: str = 'local') -> dict:
    t = (text or '').strip()
    if not t:
        return {'ok': False, 'reply': None}
    if re.search(r'(多元宇宙|omniverse|数字生态|能力图谱|宇宙状态)', t, re.I):
        return {'ok': True, 'intent': 'omniverse', 'reply': report().get('reply'), 'at': now()}
    if re.search(r'(无线连接|无线接入|连接\s*iPad|连接\s*iPhone|iPad\s*连接|iPhone\s*连接|配对\s*iPad|配对\s*iPhone|网关地址|打开网关)', t, re.I):
        from aos_omniverse_gateway import list_devices, host_presence, status as gw_status
        from aos_omniverse_gateway_http import lan_ip, DEFAULT_PORT
        ip = lan_ip()
        plat = 'ipad' if re.search(r'ipad', t, re.I) else ('iphone' if re.search(r'iphone|手机', t, re.I) else None)
        devs = list_devices()
        active = [d for d in (devs.get('devices') or []) if not d.get('revoked')]
        lines = [
            '这是设备局域网接入，不是工程 Goal——不会走项目预算。',
            f'Mac 网关：http://{ip}:{DEFAULT_PORT}/',
            f'HTTPS：https://{ip}:8443/',
            f'主机：{"在线" if host_presence().get("online") else "离线"} · 网关设备数 {gw_status().get("devices_n")}',
        ]
        if plat:
            lines.append(f'请在 {plat} 上打开上述地址 → 选平台 →「注册并连接」。')
            lines.append(f'或打开已安装的 VELTRIX App（会自动 enroll）。')
        if active:
            lines.append('已登记设备：')
            for d in active[:6]:
                lines.append(f"· {d.get('platform')} {d.get('name')} ip={d.get('last_ip') or '-'} seen={str(d.get('last_seen') or '-')[:19]}")
        else:
            lines.append('当前尚无活跃设备心跳；打开网关页完成注册即可。')
        lines.append('')
        lines.append('可点下方按钮刷新设备列表或查看网关状态。')
        markup = {
            'inline_keyboard': [
                [
                    {'text': '刷新设备', 'callback_data': 'omni:devices'},
                    {'text': '网关状态', 'callback_data': 'omni:gateway'},
                ],
                [
                    {'text': '登记 iPad', 'callback_data': 'omni:reg:ipad'},
                    {'text': '登记 iPhone', 'callback_data': 'omni:reg:iphone'},
                ],
            ]
        }
        return {'ok': True, 'intent': 'omniverse_device_link', 'reply': '\n'.join(lines), 'at': now(),
                'result': {'lan': ip, 'port': DEFAULT_PORT, 'devices': active[:6]},
                'markup': markup}
    if re.search(r'(注册.?iphone|注册.?ipad|设备注册)', t, re.I):
        from aos_omniverse_gateway import register_device
        plat = 'iphone' if 'iphone' in t.lower() or '手机' in t else ('ipad' if 'ipad' in t.lower() else 'other')
        r = register_device(name=f'nl-{plat}', platform=plat)
        return {'ok': r.get('ok'), 'intent': 'omniverse_device',
                'reply': f"设备已登记 {r.get('device_id')}。请把 enroll_secret 存入 Keychain（仅显示一次）。\n真机接入仍需开发者签名。",
                'result': {k: v for k, v in r.items() if k != 'enroll_secret'} | {
                    'enroll_secret_present': bool(r.get('enroll_secret'))}, 'at': now()}
    m_app = re.search(
        r'(?:打开应用|启动)\s*[：:]?\s*([A-Za-z\u4e00-\u9fff][\w\u4e00-\u9fff \-]{0,40})|'
        r'(?:打开|拉起来|弄出来)\s*(Safari|Finder|Notes|TextEdit|Terminal|备忘录)|'
        r'(Safari|Finder|Notes|TextEdit|Terminal|备忘录).{0,12}(?:打开|拉起来|弄出来)|'
        r'把\s*(Safari|Finder|Notes|TextEdit|Terminal|备忘录)',
        t, re.I)
    if m_app or re.search(r'(Finder|Safari|Notes|TextEdit).*(拉起来|弄出来|打开)|把\s*(Finder|Safari)', t, re.I):
        from aos_omniverse_computer import open_app
        name = ''
        if m_app:
            name = next((g for g in m_app.groups() if g), '') or ''
        if not name:
            m2 = re.search(r'(Safari|Finder|Notes|TextEdit|Terminal|备忘录)', t, re.I)
            name = m2.group(1) if m2 else ''
        name = name.strip().strip('「」"\'').split()[0] if name else ''
        if name == '备忘录':
            name = 'Notes'
        if not name:
            return {'ok': False, 'intent': 'omniverse_app', 'reply': '请说明应用名，例如「打开应用 Safari」', 'at': now()}
        r = open_app(name)
        try:
            from aos_experience import record_event
            record_event(
                kind='app_open', ok=bool(r.get('ok')),
                summary=f'open_app {name}',
                meta={'app': name, 'phase': r.get('phase')},
            )
        except Exception:
            pass
        return {'ok': r.get('ok'), 'intent': 'omniverse_app',
                'reply': f"打开 {name}：{'成功' if r.get('ok') else r.get('error') or r.get('stderr') or '失败'}"
                         + (f"（阶段 {r.get('phase')}）" if r.get('phase') else ''),
                'result': r, 'at': now()}
    if re.search(r'(跨宇宙|检查我的软件网站|联合修复)', t):
        r = cross_goal(t)
        return {'ok': True, 'intent': 'omniverse_goal',
                'reply': f"已创建统一任务 {r.get('task_id')}，触及宇宙：{','.join((r.get('plan') or {}).get('universes_touched') or [])}",
                'result': r, 'at': now()}
    if re.search(r'(派生实验世界|从操作系统宇宙|宇宙实验)', t):
        from aos_omniverse_universe import spawn_experiment
        uid = 'U1'
        for u in ('U1', 'U2', 'U3', 'U4', 'U5', 'U6', 'U7', 'U8'):
            if u in t.upper():
                uid = u
                break
        r = spawn_experiment(uid, title='NL派生', hypothesis=t[:300])
        return {'ok': r.get('ok'), 'intent': 'omniverse_spawn',
                'reply': f"{uid} 实验世界：{(r.get('world') or {}).get('id') or r.get('error')}",
                'result': r, 'at': now()}
    if re.search(r'(设备列表|已登记设备|网关状态|移动设备)', t, re.I):
        return handle_nl('无线连接 iPad', source=source)
    return {'ok': False, 'reply': None}


def handle_callback(data: str) -> dict:
    """omni:devices | omni:gateway | omni:reg:ipad|iphone"""
    raw = (data or '').strip()
    if not raw.startswith('omni:'):
        return {'ok': False, 'error': 'not_omni'}
    action = raw.split(':', 1)[1]
    if action in ('devices', 'gateway'):
        return handle_nl('网关状态' if action == 'gateway' else '设备列表', source='callback')
    if action.startswith('reg:'):
        plat = action.split(':', 1)[1]
        return handle_nl(f'注册{plat}', source='callback')
    return {'ok': False, 'reply': '未知设备按钮'}


def bootstrap() -> dict:
    RECEIPTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    inv = inventory()
    from aos_omniverse_universe import load as uni
    from aos_omniverse_graph import build
    uni()
    build()
    path = RECEIPTS / f"bootstrap-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    path.write_text(json.dumps({'at': now(), 'inventory': inv}, ensure_ascii=False, indent=2) + '\n')
    try:
        from aos_nexus_features import upsert
        upsert('veltrix-aos', name='OMNIVERSE', description='数字生态与多元宇宙',
               module='aos_omniverse.py', files=['aos_omniverse.py'], status='implemented',
               requirement_source='OMNIVERSE')
    except Exception:
        pass
    return {'ok': True, 'receipt': str(path), 'inventory': inv}


if __name__ == '__main__':
    cmd = (sys.argv[1] if len(sys.argv) > 1 else 'report').strip()
    if cmd == 'inventory':
        print(json.dumps(inventory(), ensure_ascii=False, indent=2))
    elif cmd == 'bootstrap':
        print(json.dumps(bootstrap(), ensure_ascii=False, indent=2))
    elif cmd == 'report':
        print(report().get('reply'))
    elif cmd == 'nl' and len(sys.argv) > 2:
        print(json.dumps(handle_nl(' '.join(sys.argv[2:])), ensure_ascii=False, indent=2, default=str))
    else:
        print(json.dumps({'usage': 'inventory|bootstrap|report|nl <text>'}, indent=2))
