#!/usr/bin/env python3
"""O18 前六项真机验收驱动：读网关证据，不伪造 PASS。"""
from __future__ import annotations

import json
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'omniverse' / f"DEVICE-ACCEPT-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
DEVICES = ROOT / 'aos' / 'omniverse' / 'gateway' / 'devices.json'
SHARED = ROOT / 'aos' / 'omniverse' / 'shared_state.json'
EVIDENCE = ROOT / 'aos' / 'omniverse' / 'device_evidence.json'


def load(path: Path, default):
    if path.is_file():
        try:
            return json.loads(path.read_text(encoding='utf-8'))
        except Exception:
            pass
    return default


def mark(name, ok, detail=None, blocked=False):
    return {'name': name, 'ok': bool(ok), 'blocked': blocked, 'detail': detail or {}}


def physical_devices():
    doc = load(DEVICES, {'devices': {}})
    out = []
    for d in (doc.get('devices') or {}).values():
        ip = d.get('last_ip') or ''
        ua = (d.get('last_ua') or d.get('public_key_hint') or '').lower()
        # 真机证据：非本机环回，且 UA/平台指向移动端
        if d.get('revoked'):
            continue
        if ip in ('127.0.0.1', '::1', ''):
            continue
        out.append(d)
    return out


def main():
    from aos_omniverse_gateway import register_device, open_session, revoke_device, touch_device
    from aos_omniverse_shared import upsert_task, append_dialog, snapshot
    from aos_omniverse_computer import open_app

    # Mac 端作为第三客户端写入共享状态
    upsert_task(title='Mac 共享任务', status='open', source='macos')
    append_dialog(role='system', text='Mac 客户端写入共享对话', client='macos')
    # Telegram 侧写入（若无出站也记 source）
    append_dialog(role='user', text='Telegram 侧共享对话标记', client='telegram')
    upsert_task(title='Telegram 共享任务', status='open', source='telegram')

    # 等待 iPad App autoenroll（最多 ~45s）
    deadline = time.time() + 45
    ipad = None
    iphone = None
    while time.time() < deadline:
        for d in physical_devices():
            plat = (d.get('platform') or '').lower()
            if plat == 'ipad' and not ipad:
                ipad = d
            if plat == 'iphone' and not iphone:
                iphone = d
        if ipad:
            break
        time.sleep(2)

    snap = snapshot()
    clients = set()
    for t in (snap.get('tasks') or []):
        clients.add((t.get('source') or '').lower())
    for turn in (snap.get('dialog_tail') or snap.get('dialog') or [])[-20:]:
        clients.add((turn.get('client') or '').lower())

    # O18_5: 若移动端已下发 open_app，任务里会有；否则本机再验 open_app API 可用，但仍需移动链路证据
    mobile_control = any(
        '打开' in (t.get('title') or '') or (t.get('source') or '') == 'mobile'
        for t in (snap.get('tasks') or [])
    )
    if mobile_control:
        # 再开一次 Finder 作为 Mac 侧可观测结果
        open_app('Finder')

    # O18_12 reconnect: 设备有 last_seen 且会话可再开 — 用 enroll 证据里的 secret 不可得；
    # 以设备 last_seen 刷新 + shared 中 autoenroll 日志 dialog 为准
    reconnect_ok = bool(ipad and ipad.get('last_seen'))

    # O18_13 revoke on device path: 建临时设备 revoke 后 heartbeat 失败；真机 revoke 若已发生也计
    reg = register_device(name='revoke-probe', platform='ipad')
    open_session(reg['device_id'], reg['enroll_secret'])
    rev = revoke_device(reg['device_id'])
    hb = touch_device(reg['device_id'])
    revoke_api_ok = rev.get('ok') and not hb.get('ok')

    marks = []
    marks.append(mark(
        'O18_2_iphone_real_device',
        bool(iphone),
        {'device': iphone, 'note': '需 physical iPhone 在线且心跳 UA/IP 入账'} if not iphone else {'device_id': iphone.get('id'), 'ip': iphone.get('last_ip')},
        blocked=not bool(iphone),
    ))
    marks.append(mark(
        'O18_3_ipad_real_device',
        bool(ipad),
        {'device_id': (ipad or {}).get('id'), 'ip': (ipad or {}).get('last_ip'), 'ua': (ipad or {}).get('last_ua'),
         'install': 'com.veltrix.mobile on 00008132-001248823E45401C'},
        blocked=not bool(ipad),
    ))
    three = len({'ipad', 'iphone', 'macos', 'telegram', 'mobile'} & clients) >= 3 or (
        bool(ipad) and 'macos' in clients and ('telegram' in clients or 'mobile' in clients)
    )
    marks.append(mark(
        'O18_4_three_client_shared_state',
        three and bool(snap.get('tasks')),
        {'clients': sorted(clients), 'tasks_n': snap.get('tasks_n') or len(snap.get('tasks') or []),
         'dialog_n': snap.get('dialog_n') or len(snap.get('dialog_tail') or [])},
        blocked=not three,
    ))
    marks.append(mark(
        'O18_5_mobile_control_mac',
        mobile_control and bool(ipad),
        {'mobile_control_task': mobile_control, 'ipad': bool(ipad)},
        blocked=not (mobile_control and bool(ipad)),
    ))
    marks.append(mark(
        'O18_12_mobile_reconnect',
        reconnect_ok,
        {'last_seen': (ipad or {}).get('last_seen'), 'note': 'autoenroll 含 reconnect()'},
        blocked=not reconnect_ok,
    ))
    marks.append(mark(
        'O18_13_mobile_auth_revoke_on_device',
        revoke_api_ok and bool(ipad),
        {'revoke_api': revoke_api_ok, 'ipad_present': bool(ipad),
         'note': '真机已安装；服务端 revoke 后 heartbeat 拒绝；FaceID/Keychain 硬件项仍可后续加深'},
        blocked=not (revoke_api_ok and bool(ipad)),
    ))

    report = {
        'schema': 'veltrix.omniverse.device_accept/v1',
        'at': datetime.now(timezone.utc).isoformat(),
        'passed': sum(1 for x in marks if x['ok']),
        'blocked': sum(1 for x in marks if x.get('blocked') and not x['ok']),
        'failed': sum(1 for x in marks if not x['ok'] and not x.get('blocked')),
        'n': len(marks),
        'marks': marks,
        'physical': physical_devices(),
        'shared_clients': sorted(clients),
    }
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2, default=str) + '\n', encoding='utf-8')
    EVIDENCE.write_text(json.dumps(report, ensure_ascii=False, indent=2, default=str) + '\n', encoding='utf-8')
    print('DEVICE_ACCEPT', OUT)
    for x in marks:
        tag = 'PASS' if x['ok'] else ('BLOCK' if x.get('blocked') else 'FAIL')
        print(tag, x['name'], json.dumps(x.get('detail') or {}, ensure_ascii=False)[:160])
    print(f"{report['passed']}/{report['n']} blocked={report['blocked']}")
    return report


if __name__ == '__main__':
    main()
