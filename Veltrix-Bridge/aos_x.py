#!/usr/bin/env python3
"""VELTRIX · X (Twitter) API v2 适配器。

凭据从环境 / ~/.dsh/.credentials.yaml 读取，绝不打印密钥。
- Bearer：应用级只读探测
- OAuth 1.0a（API Key/Secret + Access Token/Secret）：发帖（用户上下文）

发帖需要 Access Token；仅有 Bearer 时只能验证应用连通性。
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
RECEIPTS = ROOT / 'aos' / 'media' / 'x' / 'receipts'

API = 'https://api.x.com/2'
API_TW = 'https://api.twitter.com/2'  # 兼容别名


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _cred(name: str) -> str | None:
    import ai_hub
    return os.environ.get(name) or ai_hub.read_credential(name)


def credentials_status() -> dict:
    api_key = bool(_cred('X_API_KEY'))
    api_secret = bool(_cred('X_API_SECRET'))
    bearer = bool(_cred('X_BEARER_TOKEN'))
    access = bool(_cred('X_ACCESS_TOKEN'))
    access_secret = bool(_cred('X_ACCESS_SECRET') or _cred('X_ACCESS_TOKEN_SECRET'))
    return {
        'app': _cred('X_APP_NAME') or 'VeltrixOS',
        'has_api_key': api_key,
        'has_api_secret': api_secret,
        'has_bearer': bearer,
        'has_access_token': access,
        'has_access_secret': access_secret,
        'can_read_app': bearer,
        'can_post': api_key and api_secret and access and access_secret,
        'note': (
            '可发帖'
            if (api_key and api_secret and access and access_secret)
            else '已存 Consumer/Bearer；发帖还需 Developer Portal 生成 Access Token + Secret 写入 X_ACCESS_TOKEN / X_ACCESS_SECRET'
        ),
    }


def _write_receipt(name: str, obj: dict) -> Path:
    # strip any accidental secret fields
    safe = {k: v for k, v in obj.items() if 'token' not in k.lower() and 'secret' not in k.lower() and 'bearer' not in k.lower()}
    RECEIPTS.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = RECEIPTS / f'{name}-{uuid.uuid4().hex[:8]}.json'
    path.write_text(json.dumps(safe, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def _http(method: str, url: str, *, headers: dict | None = None, body: dict | None = None,
          timeout: int = 30) -> dict:
    data = None
    hdrs = dict(headers or {})
    if body is not None:
        data = json.dumps(body).encode('utf-8')
        hdrs.setdefault('Content-Type', 'application/json')
    req = urllib.request.Request(url, data=data, headers=hdrs, method=method.upper())
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode('utf-8', errors='replace')
            try:
                payload = json.loads(raw) if raw else {}
            except ValueError:
                payload = {'raw': raw[:500]}
            return {'ok': 200 <= resp.status < 300, 'status': resp.status, 'data': payload}
    except urllib.error.HTTPError as exc:
        err_body = exc.read().decode('utf-8', errors='replace')[:800]
        try:
            err_json = json.loads(err_body)
        except ValueError:
            err_json = {'raw': err_body}
        return {'ok': False, 'status': exc.code, 'error': err_json, 'reason': str(exc.reason)[:200]}
    except Exception as exc:  # noqa: BLE001
        return {'ok': False, 'status': -1, 'error': str(exc)[:300]}


def _oauth1_session():
    """优先 requests-oauthlib；失败则返回 None。"""
    try:
        from requests_oauthlib import OAuth1Session
    except ImportError:
        return None
    ck = _cred('X_API_KEY')
    cs = _cred('X_API_SECRET')
    at = _cred('X_ACCESS_TOKEN')
    ats = _cred('X_ACCESS_SECRET') or _cred('X_ACCESS_TOKEN_SECRET')
    if not all([ck, cs, at, ats]):
        return None
    return OAuth1Session(ck, client_secret=cs, resource_owner_key=at, resource_owner_secret=ats)


def _oauth1_header(method: str, url: str, params: dict | None = None) -> str:
    """RFC 5849 OAuth 1.0a HMAC-SHA1（无 requests 时的后备）。"""
    consumer_key = _cred('X_API_KEY') or ''
    consumer_secret = _cred('X_API_SECRET') or ''
    token = _cred('X_ACCESS_TOKEN') or ''
    token_secret = _cred('X_ACCESS_SECRET') or _cred('X_ACCESS_TOKEN_SECRET') or ''
    oauth = {
        'oauth_consumer_key': consumer_key,
        'oauth_nonce': uuid.uuid4().hex,
        'oauth_signature_method': 'HMAC-SHA1',
        'oauth_timestamp': str(int(time.time())),
        'oauth_token': token,
        'oauth_version': '1.0',
    }
    all_params = dict(params or {})
    all_params.update(oauth)
    encoded = '&'.join(
        f'{urllib.parse.quote(str(k), safe="")}'
        f'={urllib.parse.quote(str(all_params[k]), safe="")}'
        for k in sorted(all_params)
    )
    base = '&'.join([
        method.upper(),
        urllib.parse.quote(url, safe=''),
        urllib.parse.quote(encoded, safe=''),
    ])
    key = f'{urllib.parse.quote(consumer_secret, safe="")}&{urllib.parse.quote(token_secret, safe="")}'
    sig = base64.b64encode(hmac.new(key.encode(), base.encode(), hashlib.sha1).digest()).decode()
    oauth['oauth_signature'] = sig
    auth = 'OAuth ' + ', '.join(
        f'{urllib.parse.quote(k, safe="")}="{urllib.parse.quote(oauth[k], safe="")}"'
        for k in sorted(oauth)
    )
    return auth


def mint_bearer_from_consumer() -> dict:
    """用 Consumer Key/Secret 换取应用 Bearer（不打印密钥）。"""
    key = _cred('X_API_KEY')
    secret = _cred('X_API_SECRET')
    if not key or not secret:
        return {'ok': False, 'error': 'missing_consumer_key_or_secret'}
    basic = base64.b64encode(
        f'{urllib.parse.quote(key, safe="")}:{urllib.parse.quote(secret, safe="")}'.encode()
    ).decode()
    data = urllib.parse.urlencode({'grant_type': 'client_credentials'}).encode()
    req = urllib.request.Request(
        'https://api.twitter.com/oauth2/token',
        data=data,
        headers={
            'Authorization': 'Basic ' + basic,
            'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8',
        },
        method='POST',
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            payload = json.loads(resp.read().decode('utf-8'))
    except Exception as exc:  # noqa: BLE001
        return {'ok': False, 'error': str(exc)[:200]}
    token = payload.get('access_token')
    if not token:
        return {'ok': False, 'error': 'no_access_token_in_response'}
    # 写回凭据文件（覆盖旧 Bearer）
    cred_path = Path.home() / '.dsh' / '.credentials.yaml'
    if cred_path.is_file():
        import re
        lines = []
        for line in cred_path.read_text(encoding='utf-8').splitlines():
            if re.match(r'\s+X_BEARER_TOKEN:', line):
                continue
            lines.append(line)
        lines.append('  X_BEARER_TOKEN: ' + token)
        cred_path.write_text('\n'.join(lines) + '\n', encoding='utf-8')
        try:
            cred_path.chmod(0o600)
        except OSError:
            pass
    return {'ok': True, 'token_type': payload.get('token_type'), 'token_len': len(token)}


def verify_bearer() -> dict:
    """用 Bearer 探测应用级连通（公开推文 id=20）。失败则尝试用 Consumer 重铸 Bearer。"""
    st = credentials_status()
    if not st['has_bearer'] and st['has_api_key'] and st['has_api_secret']:
        minted = mint_bearer_from_consumer()
        if not minted.get('ok'):
            return {'ok': False, 'error': 'mint_failed', 'mint': minted, 'credentials': st}
        st = credentials_status()
    if not st['has_bearer']:
        return {'ok': False, 'error': 'missing_X_BEARER_TOKEN', 'credentials': st}
    bearer = _cred('X_BEARER_TOKEN')
    url = f'{API_TW}/tweets?ids=20&tweet.fields=id,text'
    r = _http('GET', url, headers={'Authorization': f'Bearer {bearer}'})
    if not r.get('ok') and st['has_api_key'] and st['has_api_secret']:
        minted = mint_bearer_from_consumer()
        if minted.get('ok'):
            bearer = _cred('X_BEARER_TOKEN')
            r = _http('GET', url, headers={'Authorization': f'Bearer {bearer}'})
            st = credentials_status()
    tweet = None
    if r.get('ok'):
        rows = (r.get('data') or {}).get('data') or []
        if rows:
            tweet = {'id': rows[0].get('id'), 'text': (rows[0].get('text') or '')[:80]}
    out = {
        'ok': bool(r.get('ok')),
        'status': r.get('status'),
        'mode': 'bearer_app',
        'probe': 'tweets?ids=20',
        'tweet': tweet,
        'credentials': st,
        'at': now(),
    }
    if not r.get('ok'):
        out['error'] = r.get('error') or r.get('reason')
    _write_receipt('verify-bearer', out)
    return out


def verify_user() -> dict:
    """OAuth1 验证用户上下文（/2/users/me）。"""
    st = credentials_status()
    if not (st['has_api_key'] and st['has_access_token'] and st['has_access_secret']):
        return {'ok': False, 'error': 'missing_access_token', 'credentials': st,
                'hint': '在 X Developer Portal → Keys and tokens 生成 Access Token and Secret，'
                        '写入凭据 X_ACCESS_TOKEN / X_ACCESS_SECRET 后重试'}
    sess = _oauth1_session()
    data = {}
    status = None
    err = None
    if sess is not None:
        try:
            resp = sess.get(
                f'{API_TW}/users/me',
                params={'user.fields': 'id,name,username'},
                timeout=30,
            )
            status = resp.status_code
            payload = resp.json() if resp.content else {}
            if resp.ok:
                data = payload.get('data') or {}
            else:
                err = payload
        except Exception as exc:  # noqa: BLE001
            err = str(exc)[:200]
    else:
        url = f'{API_TW}/users/me'
        params = {'user.fields': 'id,name,username'}
        auth = _oauth1_header('GET', url, params=params)
        r = _http('GET', url + '?' + urllib.parse.urlencode(params), headers={'Authorization': auth})
        status = r.get('status')
        if r.get('ok'):
            data = (r.get('data') or {}).get('data') or {}
        else:
            err = r.get('error') or r.get('reason')
    out = {
        'ok': bool(data.get('id')),
        'status': status,
        'mode': 'oauth1_user',
        'user': {
            'id': data.get('id'),
            'name': data.get('name'),
            'username': data.get('username'),
        } if data.get('id') else None,
        'credentials': st,
        'at': now(),
    }
    if not out['ok']:
        out['error'] = err
    _write_receipt('verify-user', out)
    return out


def post_tweet(text: str, *, dry_run: bool = False) -> dict:
    """发布推文。需要 OAuth1 用户令牌 + 应用 Read and Write 权限。"""
    text = (text or '').strip()
    if not text:
        return {'ok': False, 'error': 'empty_text'}
    if len(text) > 280:
        text = text[:277] + '...'
    st = credentials_status()
    if dry_run:
        return {'ok': True, 'dry_run': True, 'text': text, 'credentials': st}
    if not st['can_post']:
        return {
            'ok': False,
            'error': 'cannot_post_without_access_token',
            'credentials': st,
            'hint': '请到 Developer Portal 为 VeltrixOS 生成 Access Token + Secret，'
                    '加入 ~/.dsh/.credentials.yaml 的 X_ACCESS_TOKEN / X_ACCESS_SECRET',
            'text_preview': text[:80],
        }
    sess = _oauth1_session()
    tid = None
    status = None
    err = None
    if sess is not None:
        try:
            resp = sess.post(f'{API_TW}/tweets', json={'text': text}, timeout=30)
            status = resp.status_code
            payload = resp.json() if resp.content else {}
            if resp.ok:
                tid = (payload.get('data') or {}).get('id')
            else:
                err = payload
                # 权限不足时给出明确指引
                detail = ''
                if isinstance(payload, dict):
                    detail = str(payload.get('detail') or payload.get('title') or '')
                if 'oauth1 app permissions' in detail.lower() or status == 403:
                    err = {
                        'api': payload,
                        'hint': 'Developer Portal → VeltrixOS → User authentication / App permissions '
                                '设为 Read and Write（或 Read/Write/DM），保存后重新生成 Access Token+Secret 并更新凭据',
                    }
        except Exception as exc:  # noqa: BLE001
            err = str(exc)[:200]
    else:
        url = f'{API_TW}/tweets'
        auth = _oauth1_header('POST', url)
        r = _http('POST', url, headers={'Authorization': auth}, body={'text': text})
        status = r.get('status')
        if r.get('ok'):
            tid = ((r.get('data') or {}).get('data') or {}).get('id')
        else:
            err = r.get('error') or r.get('reason')
    out = {
        'ok': bool(tid),
        'status': status,
        'tweet_id': tid,
        'url': f'https://x.com/i/status/{tid}' if tid else None,
        'text_len': len(text),
        'at': now(),
    }
    if not out['ok']:
        out['error'] = err
    _write_receipt('post', out)
    return out


def publish_campaign_copy(copy_zh: str = '', copy_en: str = '', *, prefer: str = 'zh') -> dict:
    """Media Director 调用：优先中文，可附英文（分两条或合并短讯）。"""
    primary = (copy_zh if prefer == 'zh' else copy_en) or copy_zh or copy_en
    if not primary:
        return {'ok': False, 'error': 'no_copy'}
    # X 单条 280；过长截断
    body = primary.strip()
    if len(body) > 280:
        body = body[:277] + '...'
    return post_tweet(body)


if __name__ == '__main__':
    import argparse
    p = argparse.ArgumentParser(description='VELTRIX X adapter')
    p.add_argument('action', choices=['status', 'verify', 'verify-user', 'post'])
    p.add_argument('--text', default='')
    p.add_argument('--dry-run', action='store_true')
    args = p.parse_args()
    if args.action == 'status':
        print(json.dumps(credentials_status(), ensure_ascii=False, indent=2))
    elif args.action == 'verify':
        print(json.dumps(verify_bearer(), ensure_ascii=False, indent=2))
    elif args.action == 'verify-user':
        print(json.dumps(verify_user(), ensure_ascii=False, indent=2))
    else:
        print(json.dumps(post_tweet(args.text, dry_run=args.dry_run), ensure_ascii=False, indent=2))
