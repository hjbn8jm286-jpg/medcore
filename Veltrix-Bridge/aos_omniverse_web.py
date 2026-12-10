#!/usr/bin/env python3
"""OMNIVERSE O8 · Web Universe（API 优先；浏览器：真实打开 URL；抓取默认禁止）。"""
from __future__ import annotations

import json
import re
import subprocess
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path.home() / 'Veltrix-Workspace'
RECEIPT = ROOT / 'aos' / 'receipts' / 'omniverse'


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def adapters() -> dict:
    return {
        'schema': 'veltrix.omniverse.web/v1',
        'at': now(),
        'adapters': [
            {'id': 'notion', 'status': 'available', 'via': 'notion.py API'},
            {'id': 'local_docs', 'status': 'available', 'via': 'search/fsearch'},
            {'id': 'browser_open_url', 'status': 'available', 'via': 'open/Safari osascript',
             'note': '真实打开 URL；非 DOM 自动化'},
            {'id': 'browser_automation', 'status': 'partial', 'via': 'open_url_only',
             'note': '无 Playwright/Selenium 深自动化；不得绕过验证码/登录保护'},
            {'id': 'public_web_scrape', 'status': 'forbidden_default',
             'note': '默认禁止；需显式授权适配器'},
        ],
    }


def notion_status() -> dict:
    try:
        import notion
        return {'ok': True, 'status': notion.status()}
    except Exception as e:
        return {'ok': False, 'error': str(e)[:160]}


def research(topic: str) -> dict:
    """授权范围内研究：复用 vitalis lung / 本地检索。"""
    try:
        from aos_vitalis_lung import research as lung
        return lung(topic, allow_public_web=False)
    except Exception as e:
        return {'ok': False, 'error': str(e)[:200]}


def _normalize_url(url: str) -> str | None:
    u = (url or '').strip()
    if not u:
        return None
    if not re.match(r'^https?://', u, re.I):
        if re.match(r'^[\w.-]+\.[a-z]{2,}', u, re.I):
            u = 'https://' + u
        else:
            return None
    p = urlparse(u)
    if p.scheme not in ('http', 'https') or not p.netloc:
        return None
    # 拒绝明显危险 scheme
    if any(x in u.lower() for x in ('javascript:', 'data:', 'file:')):
        return None
    return u


def open_url(url: str, *, browser: str = 'Safari') -> dict:
    """在本机真实打开 URL（macOS open / osascript）。"""
    u = _normalize_url(url)
    if not u:
        return {'ok': False, 'phase': 'failed', 'error': 'bad_url'}
    browser = browser or 'Safari'
    try:
        # open -a Safari URL 为真实系统调用
        p = subprocess.run(
            ['open', '-a', browser, u],
            capture_output=True, text=True, timeout=30,
        )
        ok = p.returncode == 0
        row = {
            'ok': ok,
            'phase': 'succeeded' if ok else 'failed',
            'url': u,
            'browser': browser,
            'stderr': (p.stderr or '')[:200],
            'at': now(),
            'note': '已发出打开命令；页面内容/登录态不保证',
        }
    except Exception as e:
        row = {'ok': False, 'phase': 'failed', 'error': str(e)[:200], 'url': u, 'at': now()}
    RECEIPT.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = RECEIPT / f"web-open-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"
    path.write_text(json.dumps(row, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    row['receipt'] = str(path)
    try:
        from aos_experience import record_event
        record_event(kind='browser_open_url', ok=bool(row.get('ok')),
                     summary=f'open {u[:80]}', meta={'browser': browser})
    except Exception:
        pass
    return row


def handle_nl(text: str) -> dict | None:
    t = (text or '').strip()
    if not t:
        return None
    if re.search(r'(浏览器能力|web\s*适配器|网页自动化状态)', t, re.I):
        ad = adapters()
        lines = ['【Web / 浏览器能力】']
        for a in ad['adapters']:
            lines.append(f"· {a['id']}: {a['status']} — {a.get('note') or a.get('via')}")
        return {'ok': True, 'intent': 'omniverse_web', 'reply': '\n'.join(lines), 'result': ad}
    m = re.search(
        r'(用\s*(Safari|Chrome)?\s*)?(打开|访问)\s*(网页|网站|链接)?\s*'
        r'(https?://\S+|[\w.-]+\.[a-z]{2,}[^\s]*)',
        t, re.I)
    if m or re.search(r'https?://\S+', t):
        browser = 'Safari'
        mb = re.search(r'(Safari|Chrome)', t, re.I)
        if mb:
            browser = mb.group(1)
        url = None
        if m:
            url = m.group(5)
        if not url:
            mu = re.search(r'(https?://\S+)', t)
            url = mu.group(1) if mu else None
        r = open_url(url or '', browser=browser)
        return {
            'ok': bool(r.get('ok')), 'intent': 'omniverse_web',
            'reply': (
                f"已在 {browser} 打开：{r.get('url')}\n"
                f"阶段：{r.get('phase')}\n"
                f"{r.get('note') or r.get('error') or ''}"
            ),
            'result': r,
        }
    return None
