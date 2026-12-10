#!/usr/bin/env python3
"""夜莺 · Telegram 语音转文字（已实测验证）。

流水线：下载 voice/audio → ffmpeg 转 WAV → STT → 回显文本 → 交由 Nexus NL。
高风险操作仍走原有审批；识别失败不假装成功。
"""
from __future__ import annotations

import json
import subprocess
import urllib.request
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
VOICE_DIR = ROOT / 'aos' / 'nexus' / 'voice'
STATUS = ROOT / 'aos' / 'nexus' / 'voice_status.json'
RECEIPTS = ROOT / 'aos' / 'receipts' / 'nexus-voice'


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


def ffmpeg_exe() -> str | None:
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        pass
    from shutil import which
    return which('ffmpeg')


def stt_backend_probe() -> dict:
    """探测可用后端；仅在实测通过后标记 verified。"""
    info = {
        'ffmpeg': bool(ffmpeg_exe()),
        'speech_recognition': False,
        'google_stt': False,
        'apple_speech': False,
        'verified': False,
        'primary': None,
        'at': now(),
    }
    try:
        import speech_recognition as sr  # noqa: F401
        info['speech_recognition'] = True
    except Exception:
        pass
    # 实测 Google：用本机 say 生成短音频
    probe = self_test(quick=True)
    if probe.get('ok') and probe.get('backend') == 'google':
        info['google_stt'] = True
        info['verified'] = True
        info['primary'] = 'google'
        info['probe_text'] = probe.get('text')
        info['expected'] = probe.get('expected')
    info['apple_speech'] = False  # 需用户授权，当前环境实测超时，不标完成
    _write(STATUS, info)
    return info


def to_wav(src: Path, dst: Path) -> dict:
    exe = ffmpeg_exe()
    if not exe:
        return {'ok': False, 'error': 'ffmpeg_missing', 'hint': 'pip install imageio-ffmpeg'}
    dst.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    cmd = [
        exe, '-y', '-i', str(src),
        '-ac', '1', '-ar', '16000',
        str(dst),
    ]
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    except (subprocess.TimeoutExpired, OSError) as e:
        return {'ok': False, 'error': 'ffmpeg_failed', 'detail': str(e)[:200]}
    if p.returncode != 0 or not dst.is_file():
        return {'ok': False, 'error': 'ffmpeg_convert', 'stderr': (p.stderr or '')[-400:]}
    return {'ok': True, 'wav': str(dst), 'bytes': dst.stat().st_size}


def recognize_wav(wav: Path, *, language: str = 'zh-CN') -> dict:
    try:
        import speech_recognition as sr
    except Exception:
        return {'ok': False, 'error': 'speech_recognition_missing',
                'hint': 'pip install SpeechRecognition'}
    if not wav.is_file():
        return {'ok': False, 'error': 'wav_missing'}
    r = sr.Recognizer()
    try:
        with sr.AudioFile(str(wav)) as source:
            audio = r.record(source)
        text = r.recognize_google(audio, language=language)
        text = (text or '').strip()
        if not text:
            return {'ok': False, 'error': 'empty_transcript', 'backend': 'google'}
        # 项目专有词表纠偏（VELTRIX / MedCore / Codex …）
        try:
            from aos_liberty_nl import normalize_lexicon
            text = normalize_lexicon(text)
        except Exception:
            pass
        # Google STT 无官方置信度；短结果标记低置信供用户纠正
        low_conf = len(text) < 4 or text in ('嗯', '啊', '呃', '那个')
        return {
            'ok': True, 'text': text, 'backend': 'google', 'language': language,
            'low_confidence': low_conf,
            'confidence': 0.45 if low_conf else 0.8,
        }
    except sr.UnknownValueError:
        # 中文失败时再试英文
        if language.startswith('zh'):
            return recognize_wav(wav, language='en-US')
        return {'ok': False, 'error': 'unintelligible', 'backend': 'google'}
    except sr.RequestError as e:
        return {'ok': False, 'error': 'stt_network', 'detail': str(e)[:200], 'backend': 'google'}
    except Exception as e:
        return {'ok': False, 'error': 'stt_failed', 'detail': str(e)[:200]}


def download_telegram_file(token: str, file_id: str, dest: Path) -> dict:
    import aos_telegram as tg
    meta = tg.api(token, 'getFile', {'file_id': file_id})
    fpath = meta.get('file_path')
    if not fpath:
        return {'ok': False, 'error': 'no_file_path', 'meta': meta}
    url = f'https://api.telegram.org/file/bot{token}/{fpath}'
    dest.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        with urllib.request.urlopen(url, timeout=60) as resp:
            data = resp.read()
        dest.write_bytes(data)
        try:
            dest.chmod(0o600)
        except OSError:
            pass
    except Exception as e:
        return {'ok': False, 'error': 'download_failed', 'detail': str(e)[:200]}
    return {'ok': True, 'path': str(dest), 'bytes': len(data), 'telegram_path': fpath}


def transcribe_path(src: Path, *, language: str = 'zh-CN') -> dict:
    VOICE_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
    wid = uuid.uuid4().hex[:12]
    wav = VOICE_DIR / f'{wid}.wav'
    if src.suffix.lower() in ('.wav',):
        conv = {'ok': True, 'wav': str(src)}
        wav = src
    else:
        conv = to_wav(src, wav)
        if not conv.get('ok'):
            return conv
    rec = recognize_wav(Path(conv['wav']), language=language)
    rec['convert'] = {k: conv[k] for k in conv if k != 'ok'}
    rec['source'] = str(src)
    if rec.get('ok'):
        _write(RECEIPTS / f'{wid}.json', {
            'at': now(), 'id': wid, 'text': rec.get('text'),
            'backend': rec.get('backend'), 'source': str(src),
        })
    return rec


def transcribe_telegram_voice(token: str, voice_obj: dict, *,
                              language: str = 'zh-CN') -> dict:
    file_id = voice_obj.get('file_id')
    if not file_id:
        return {'ok': False, 'error': 'missing_file_id'}
    duration = voice_obj.get('duration')
    if isinstance(duration, int) and duration > 120:
        return {'ok': False, 'error': 'voice_too_long', 'duration': duration,
                'hint': '请发送不超过 2 分钟的语音指令'}
    VOICE_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
    wid = uuid.uuid4().hex[:12]
    # Telegram voice 多为 .oga
    raw = VOICE_DIR / f'{wid}.oga'
    dl = download_telegram_file(token, file_id, raw)
    if not dl.get('ok'):
        return dl
    out = transcribe_path(raw, language=language)
    out['duration'] = duration
    out['file_id_suffix'] = file_id[-8:]
    out['download_bytes'] = dl.get('bytes')
    return out


def extract_voice(msg: dict) -> dict | None:
    """从 Telegram message 提取 voice / audio（无文字时）。"""
    if not isinstance(msg, dict):
        return None
    if msg.get('voice'):
        return {'kind': 'voice', 'obj': msg['voice']}
    if msg.get('audio'):
        return {'kind': 'audio', 'obj': msg['audio']}
    return None


def self_test(*, quick: bool = False) -> dict:
    """本机实测：say → wav → STT。quick 复用已有 sample。"""
    tmp = Path('/tmp/veltrix-asr-probe')
    tmp.mkdir(parents=True, exist_ok=True)
    expected = '你现在能帮我做什么'
    wav = tmp / 'sample.wav'
    aiff = tmp / 'sample.aiff'
    if not wav.is_file() or not quick:
        # 生成语音
        voices = ['Tingting', 'Meijia', 'Sinji', 'Kathy']
        said = False
        for v in voices:
            p = subprocess.run(
                ['say', '-v', v, expected, '-o', str(aiff)],
                capture_output=True, text=True, timeout=30)
            if p.returncode == 0 and aiff.is_file():
                said = True
                break
        if not said:
            subprocess.run(['say', expected, '-o', str(aiff)],
                           capture_output=True, text=True, timeout=30)
        if aiff.is_file():
            subprocess.run(
                ['afconvert', '-f', 'WAVE', '-d', 'LEI16', str(aiff), str(wav)],
                capture_output=True, text=True, timeout=30)
        if not wav.is_file() and ffmpeg_exe():
            # fallback via ffmpeg from aiff
            to_wav(aiff, wav)
    if not wav.is_file():
        return {'ok': False, 'error': 'cannot_synthesize_sample'}
    rec = recognize_wav(wav, language='zh-CN')
    if not rec.get('ok'):
        return {**rec, 'expected': expected}
    text = rec.get('text') or ''
    # 宽松匹配：关键片段
    ok = ('帮我' in text) or ('做什么' in text) or (expected in text) or ('能帮' in text)
    result = {
        'ok': ok,
        'text': text,
        'expected': expected,
        'backend': rec.get('backend'),
        'match': ok,
        'at': now(),
    }
    _write(RECEIPTS / 'self_test.json', result)
    return result


if __name__ == '__main__':
    import sys
    cmd = (sys.argv[1] if len(sys.argv) > 1 else 'probe').strip()
    if cmd == 'probe':
        print(json.dumps(stt_backend_probe(), ensure_ascii=False, indent=2))
    elif cmd == 'test':
        print(json.dumps(self_test(quick=False), ensure_ascii=False, indent=2))
    elif cmd == 'file' and len(sys.argv) > 2:
        print(json.dumps(transcribe_path(Path(sys.argv[2])), ensure_ascii=False, indent=2))
    else:
        print(json.dumps({'ok': False, 'error': 'usage: probe|test|file <path>'}, indent=2))
        raise SystemExit(2)
