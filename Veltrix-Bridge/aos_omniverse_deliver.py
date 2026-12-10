#!/usr/bin/env python3
"""OMNIVERSE · 跨设备成果统一投递（Telegram + 设备离线队列）。

不假装设备已收到：队列写入成功 ≠ App 已展示；须设备下次拉取。
"""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUTBOX = ROOT / 'aos' / 'omniverse' / 'deliveries'
RECEIPT = ROOT / 'aos' / 'receipts' / 'omniverse'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2, default=str) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def _default_chat_id() -> int | None:
    try:
        import aos_telegram as tg
        cfg = tg.load_cfg()
        chats = cfg.get('allowed_chat_ids') or []
        return int(chats[0]) if chats else None
    except Exception:
        return None


def deliver_result(*, path: str | Path | None = None, text: str | None = None,
                   caption: str | None = None, chat_id: int | None = None,
                   platforms: list[str] | None = None,
                   title: str = 'VELTRIX 成果') -> dict:
    """投递到 Telegram（若可）并为活跃设备入离线队列。

    platforms: 可选过滤 ipad/iphone；默认全部活跃设备。
    """
    did = 'D-' + uuid.uuid4().hex[:12]
    channels = {}
    file_path = Path(path) if path else None
    if file_path and not file_path.is_file():
        return {'ok': False, 'error': 'file_missing', 'path': str(file_path)}

    # 1) Telegram
    cid = chat_id if chat_id is not None else _default_chat_id()
    if cid is not None and file_path:
        try:
            from aos_omniverse_media import send_result_file
            tr = send_result_file(cid, file_path, caption=caption or title)
            channels['telegram'] = {
                'ok': bool(tr.get('ok')), 'chat_id': cid,
                'error': tr.get('error'), 'phase': 'succeeded' if tr.get('ok') else 'failed',
            }
        except Exception as e:
            channels['telegram'] = {'ok': False, 'error': str(e)[:160], 'phase': 'failed'}
    elif cid is not None and text:
        try:
            import aos_telegram as tg
            token = (Path.home() / '.veltrix-aos-telegram-bot-token').read_text().strip()
            tg.send(token, int(cid), (caption or title) + '\n\n' + (text or '')[:3000])
            channels['telegram'] = {'ok': True, 'chat_id': cid, 'phase': 'succeeded'}
        except Exception as e:
            channels['telegram'] = {'ok': False, 'error': str(e)[:160], 'phase': 'failed'}
    else:
        channels['telegram'] = {
            'ok': False, 'phase': 'skipped',
            'error': 'no_chat_or_payload',
            'note': '无 allowlist chat 或无可发送内容',
        }

    # 2) 设备离线队列（App 拉取前不算送达）
    device_rows = []
    try:
        from aos_omniverse_gateway import list_devices, enqueue_offline
        plat_filter = {p.lower() for p in (platforms or [])} or None
        for d in (list_devices().get('devices') or []):
            if d.get('revoked'):
                continue
            plat = (d.get('platform') or '').lower()
            if plat_filter and plat not in plat_filter:
                continue
            task = {
                'type': 'result_delivery',
                'delivery_id': did,
                'title': title,
                'caption': caption or title,
                'text': (text or '')[:2000],
                'file_name': file_path.name if file_path else None,
                'file_path': str(file_path) if file_path else None,
                'at': now(),
                'status': 'queued_for_device',
                'note': '设备下次心跳/拉取前不得视为已读',
            }
            q = enqueue_offline(d.get('device_id') or d.get('id') or 'unknown', task)
            device_rows.append({
                'device_id': d.get('device_id') or d.get('id'),
                'platform': plat,
                'name': d.get('name'),
                'queued': bool(q.get('ok')),
                'phase': 'queued',
            })
    except Exception as e:
        device_rows.append({'ok': False, 'error': str(e)[:160], 'phase': 'failed'})

    channels['devices'] = {
        'n': len(device_rows),
        'rows': device_rows,
        'phase': 'queued' if device_rows else 'skipped',
        'note': 'queued≠delivered_on_device',
    }

    doc = {
        'schema': 'veltrix.omniverse.delivery/v1',
        'id': did,
        'at': now(),
        'title': title,
        'path': str(file_path) if file_path else None,
        'channels': channels,
        'ok': bool(channels.get('telegram', {}).get('ok')) or any(
            r.get('queued') for r in device_rows if isinstance(r, dict)),
    }
    OUTBOX.mkdir(parents=True, exist_ok=True, mode=0o700)
    _write(OUTBOX / f'{did}.json', doc)
    RECEIPT.mkdir(parents=True, exist_ok=True, mode=0o700)
    _write(RECEIPT / f'deliver-{did}.json', doc)
    try:
        from aos_experience import record_event
        record_event(
            kind='result_delivery', ok=bool(doc.get('ok')),
            summary=f'deliver {did} tg={channels.get("telegram",{}).get("phase")} devices={len(device_rows)}',
            meta={'id': did},
        )
    except Exception:
        pass
    return doc


def handle_nl(text: str, *, chat_id: int | None = None) -> dict | None:
    t = (text or '').strip()
    if not t:
        return None
    if not re.search(r'(回传成果|发送成果|把结果发给|成果同步|同步到\s*iPad|同步到\s*iPhone|发给平板)', t, re.I):
        return None
    # 找最近 receipt / delivery 候选
    candidates = []
    for folder in (
        ROOT / 'aos' / 'receipts' / 'genesis',
        ROOT / 'aos' / 'receipts' / 'omniverse',
        ROOT / 'aos' / 'omniverse' / 'media',
    ):
        if not folder.is_dir():
            continue
        for p in sorted(folder.glob('*'), key=lambda x: x.stat().st_mtime, reverse=True)[:8]:
            if p.is_file() and p.suffix in ('.json', '.txt', '.md'):
                candidates.append(p)
    target = candidates[0] if candidates else None
    platforms = []
    if re.search(r'ipad|平板', t, re.I):
        platforms.append('ipad')
    if re.search(r'iphone|手机', t, re.I):
        platforms.append('iphone')
    if target:
        r = deliver_result(
            path=target, chat_id=chat_id, platforms=platforms or None,
            title='成果回传', caption=f'按你的指令回传：{target.name}',
        )
    else:
        r = deliver_result(
            text='当前没有找到可回传的成果文件；已登记空投递意图。请先完成一项带回执的任务。',
            chat_id=chat_id, platforms=platforms or None,
            title='成果回传（无可附文件）',
        )
    tg = (r.get('channels') or {}).get('telegram') or {}
    dev = (r.get('channels') or {}).get('devices') or {}
    reply = (
        f"成果投递 {r.get('id')}\n"
        f"Telegram：{tg.get('phase')}{' ✓' if tg.get('ok') else ''}\n"
        f"设备队列：{dev.get('n') or 0} 台（queued≠已在 App 展示）\n"
        f"文件：{r.get('path') or '（仅文字）'}\n"
        f"{'投递登记成功' if r.get('ok') else '投递未完全成功'}。"
    )
    return {'ok': bool(r.get('ok')), 'intent': 'omniverse_deliver', 'reply': reply, 'result': r}
