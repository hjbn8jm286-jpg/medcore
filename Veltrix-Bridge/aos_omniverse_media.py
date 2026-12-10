#!/usr/bin/env python3
"""OMNIVERSE O1 · Telegram 图片/文件接收分析与成果回传（真实下载，非空壳）。"""
from __future__ import annotations

import json
import mimetypes
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
MEDIA = ROOT / 'aos' / 'omniverse' / 'media'
RECEIPTS = ROOT / 'aos' / 'receipts' / 'omniverse'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.chmod(0o600)
    tmp.replace(path)


def extract_media(msg: dict) -> dict | None:
    if not isinstance(msg, dict):
        return None
    if msg.get('photo'):
        # 取最大尺寸
        photos = msg['photo']
        best = max(photos, key=lambda p: int(p.get('file_size') or 0))
        return {'kind': 'photo', 'obj': best, 'caption': msg.get('caption') or ''}
    if msg.get('document'):
        return {'kind': 'document', 'obj': msg['document'], 'caption': msg.get('caption') or ''}
    return None


def download_file(token: str, file_id: str, dest: Path) -> dict:
    import aos_telegram as tg
    meta = tg.api(token, 'getFile', {'file_id': file_id})
    fpath = meta.get('file_path')
    if not fpath:
        return {'ok': False, 'error': 'no_file_path', 'meta': meta}
    url = f'https://api.telegram.org/file/bot{token}/{fpath}'
    dest.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        with urllib.request.urlopen(url, timeout=90) as resp:
            data = resp.read()
        dest.write_bytes(data)
        dest.chmod(0o600)
    except Exception as e:
        return {'ok': False, 'error': 'download_failed', 'detail': str(e)[:200]}
    return {'ok': True, 'path': str(dest), 'bytes': len(data), 'telegram_path': fpath}


def analyze_local(path: Path, *, caption: str = '', kind: str = 'file') -> dict:
    """本地分析：元数据 + 文本抽样；无视觉模型时不假装看懂图片。"""
    out = {
        'ok': True, 'kind': kind, 'path': str(path), 'bytes': path.stat().st_size if path.is_file() else 0,
        'caption': caption[:500], 'at': now(),
    }
    suffix = path.suffix.lower()
    out['mime'] = mimetypes.guess_type(str(path))[0]
    if kind == 'photo' or suffix in ('.jpg', '.jpeg', '.png', '.webp', '.gif'):
        out['vision'] = {
            'ok': False,
            'gap': True,
            'note': '尚未接入已授权视觉模型；已保存原图供后续分析，不假装已理解画面内容',
        }
        if caption:
            out['interpreted_from_caption'] = caption[:500]
            out['vision']['caption_used'] = True
    elif suffix in ('.txt', '.md', '.json', '.csv', '.py', '.log'):
        try:
            text = path.read_text(encoding='utf-8', errors='ignore')[:4000]
            out['text_preview'] = text
            out['lines'] = text.count('\n') + 1
        except Exception as e:
            out['text_error'] = str(e)[:120]
    else:
        out['note'] = '二进制/未知类型：已存档，待专用解析器'
    return out


def ingest_telegram_media(token: str, msg: dict) -> dict:
    extracted = extract_media(msg)
    if not extracted:
        return {'ok': False, 'error': 'no_media'}
    obj = extracted['obj']
    file_id = obj.get('file_id')
    if not file_id:
        return {'ok': False, 'error': 'missing_file_id'}
    MEDIA.mkdir(parents=True, exist_ok=True, mode=0o700)
    import uuid
    wid = uuid.uuid4().hex[:12]
    name = obj.get('file_name') or f"{extracted['kind']}-{wid}"
    # photo 常无扩展名
    if extracted['kind'] == 'photo' and '.' not in name:
        name += '.jpg'
    dest = MEDIA / f'{wid}-{Path(name).name}'
    dl = download_file(token, file_id, dest)
    if not dl.get('ok'):
        return dl
    analysis = analyze_local(dest, caption=extracted.get('caption') or '', kind=extracted['kind'])
    receipt = {
        'at': now(), 'id': wid, 'kind': extracted['kind'],
        'download': dl, 'analysis': analysis,
    }
    RECEIPTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    _write(RECEIPTS / f'media-{wid}.json', receipt)
    # 写入共享记忆（摘要，不含密钥）
    try:
        from aos_nexus_memory import put
        put('task_live', {
            'omniverse_media': wid, 'kind': extracted['kind'],
            'caption': (extracted.get('caption') or '')[:200],
            'path': str(dest),
        }, source='user_stated', agent='telegram', tags=['omniverse', 'media'])
    except Exception:
        pass
    reply = (
        f"已接收{('图片' if extracted['kind']=='photo' else '文件')}并保存。\n"
        f"大小：{dl.get('bytes')} 字节\n"
    )
    if analysis.get('interpreted_from_caption'):
        reply += f"说明文字：{analysis['interpreted_from_caption'][:200]}\n"
    if analysis.get('vision', {}).get('gap'):
        reply += '图片内容：暂无视觉理解能力（已如实记录缺口），可补充文字说明要做什么。\n'
    if analysis.get('text_preview'):
        reply += '文本预览已提取，可说「分析这个文件」继续。\n'
    reply += f'归档号：{wid}'
    return {'ok': True, 'reply': reply, 'receipt': receipt, 'path': str(dest), 'id': wid}


def send_document(token: str, chat_id: int, path: Path, *, caption: str = '') -> dict:
    """成果回传：真实 multipart upload。"""
    path = Path(path)
    if not path.is_file():
        return {'ok': False, 'error': 'file_missing'}
    import aos_telegram as tg
    # Telegram sendDocument via multipart
    boundary = '----VeltrixOmni' + datetime.now(timezone.utc).strftime('%H%M%S')
    file_bytes = path.read_bytes()
    filename = path.name
    parts = []
    def add_field(name: str, value: str):
        parts.append(
            f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'.encode()
        )
    add_field('chat_id', str(chat_id))
    if caption:
        add_field('caption', caption[:1000])
    parts.append(
        (
            f'--{boundary}\r\n'
            f'Content-Disposition: form-data; name="document"; filename="{filename}"\r\n'
            f'Content-Type: application/octet-stream\r\n\r\n'
        ).encode() + file_bytes + b'\r\n'
    )
    parts.append(f'--{boundary}--\r\n'.encode())
    body = b''.join(parts)
    url = f'https://api.telegram.org/bot{token}/sendDocument'
    req = urllib.request.Request(
        url, data=body,
        headers={'Content-Type': f'multipart/form-data; boundary={boundary}'},
        method='POST',
    )
    try:
        with urllib.request.urlopen(req, timeout=120) as resp:
            data = json.loads(resp.read().decode())
        return {'ok': bool(data.get('ok')), 'result': data}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200]}


def send_result_file(chat_id: int, path: str | Path, *, caption: str = '') -> dict:
    try:
        import aos_telegram as tg
        token = (Path.home() / '.veltrix-aos-telegram-bot-token').read_text().strip()
        return send_document(token, int(chat_id), Path(path), caption=caption)
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200]}
