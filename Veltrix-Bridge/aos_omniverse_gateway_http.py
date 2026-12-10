#!/usr/bin/env python3
"""OMNIVERSE · LAN 移动网关 HTTP（私网绑定；设备注册/会话/共享状态/Mac 动作）。"""
from __future__ import annotations

import json
import os
import socket
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

ROOT = Path.home() / 'Veltrix-Workspace'
PIDFILE = ROOT / 'aos' / 'omniverse' / 'gateway.pid'
STATUS = ROOT / 'aos' / 'omniverse' / 'gateway_http.json'
DEFAULT_PORT = 8765


def lan_ip() -> str:
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(('8.8.8.8', 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return '127.0.0.1'


MOBILE_HTML = '''<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"/>
<meta name="apple-mobile-web-app-capable" content="yes"/>
<title>VELTRIX Mobile</title>
<style>
:root{--bg:#0f1419;--fg:#e7ecf1;--acc:#3d9cf0;--mut:#8b98a5;--ok:#3dd68c;--bad:#f07178}
*{box-sizing:border-box}body{margin:0;font:16px/1.45 -apple-system,BlinkMacSystemFont,sans-serif;background:var(--bg);color:var(--fg);padding:16px}
h1{font-size:1.25rem;margin:0 0 8px}h2{font-size:1rem;margin:20px 0 8px;color:var(--mut)}
.card{background:#1a222c;border-radius:12px;padding:12px;margin:8px 0}
button,.btn{display:inline-block;background:var(--acc);color:#fff;border:0;border-radius:10px;padding:10px 14px;margin:4px 4px 4px 0;font-size:15px}
button.secondary{background:#2a3542}button.danger{background:#c44}
input,select{width:100%;padding:10px;border-radius:8px;border:1px solid #334;background:#0f1419;color:var(--fg);margin:6px 0}
.ok{color:var(--ok)}.bad{color:var(--bad)}.mut{color:var(--mut);font-size:13px}
pre{white-space:pre-wrap;word-break:break-word;font-size:12px;background:#0b1016;padding:8px;border-radius:8px}
</style>
</head>
<body>
<h1>VELTRIX 指挥中心</h1>
<p class="mut" id="hostline">主机状态加载中…</p>
<div class="card">
<label>设备类型</label>
<select id="platform"><option value="iphone">iPhone</option><option value="ipad">iPad</option></select>
<label>显示名</label>
<input id="name" placeholder="我的 iPhone"/>
<button onclick="enroll()">注册并连接</button>
<button class="secondary" onclick="heartbeat()">心跳</button>
<button class="danger" onclick="doRevoke()">撤销本机</button>
</div>
<div class="card">
<button onclick="macOpen('Finder')">打开 Finder</button>
<button onclick="macOpen('Safari')">打开 Safari</button>
<button onclick="macOpen('TextEdit')">打开 TextEdit</button>
<button class="secondary" onclick="newTask()">创建共享任务</button>
<button class="secondary" onclick="refreshShared()">刷新共享状态</button>
<button class="secondary" onclick="reconnect()">断线重连测试</button>
<button onclick="pullOutbox()">拉取成果队列</button>
</div>
<pre id="log"></pre>
<script>
const S={device_id:localStorage.getItem('vx_device_id')||'', secret:localStorage.getItem('vx_secret')||'', session_id:localStorage.getItem('vx_session_id')||''};
const log=t=>{document.getElementById('log').textContent=t+(document.getElementById('log').textContent?'\\n---\\n'+document.getElementById('log').textContent:'')};
async function api(path, body, method){
  const opt={method:method||(body?'POST':'GET'), headers:{'Content-Type':'application/json'}};
  if(body) opt.body=JSON.stringify(body);
  if(S.session_id) opt.headers['X-Veltrix-Session']=S.session_id;
  const r=await fetch(path,opt); return r.json();
}
async function refreshHost(){
  const j=await api('/v1/host/presence');
  const on=j.host&&j.host.online; const el=document.getElementById('hostline');
  el.innerHTML=on?'<span class="ok">Mac 在线</span> — 可下发任务':'<span class="bad">Mac 离线/未知</span> — 不得假装已执行';
  if(j.host&&j.host.note) el.innerHTML+='<div class="mut">'+j.host.note+'</div>';
}
async function enroll(){
  const platform=document.getElementById('platform').value;
  const name=document.getElementById('name').value||platform;
  const reg=await api('/v1/device/register',{name,platform,ua:navigator.userAgent});
  if(!reg.ok){log(JSON.stringify(reg));return;}
  S.device_id=reg.device_id; S.secret=reg.enroll_secret;
  localStorage.setItem('vx_device_id',S.device_id); localStorage.setItem('vx_secret',S.secret);
  const ses=await api('/v1/session/open',{device_id:S.device_id,enroll_secret:S.secret});
  S.session_id=ses.session_id||''; localStorage.setItem('vx_session_id',S.session_id);
  await api('/v1/dialog/append',{role:'user',text:'设备已连接 '+platform,client:platform});
  log('已注册 '+S.device_id+' session='+S.session_id);
  heartbeat(); refreshShared();
}
async function heartbeat(){
  if(!S.device_id){log('尚未注册');return;}
  const j=await api('/v1/device/heartbeat',{device_id:S.device_id,session_id:S.session_id,ua:navigator.userAgent});
  log('心跳 '+JSON.stringify(j));
  if(j.outbox&&j.outbox.n){ log('待收成果 '+j.outbox.n+' 条'); }
  refreshHost();
}
async function pullOutbox(){
  if(!S.device_id){log('尚未注册');return;}
  const j=await api('/v1/device/outbox/pull',{device_id:S.device_id,limit:10});
  log('拉取队列 '+JSON.stringify(j,null,2));
  if(j.items&&j.items.length){
    const ids=j.items.map(x=>x.id).filter(Boolean);
    const ack=await api('/v1/device/outbox/ack',{device_id:S.device_id,queue_ids:ids});
    log('已确认 '+JSON.stringify(ack));
  }
}
async function macOpen(app){
  const j=await api('/v1/mac/open_app',{app});
  log('打开 '+app+': '+JSON.stringify(j));
  await api('/v1/shared/task',{title:'移动端打开 '+app,status:j.ok?'done':'failed',source:'mobile'});
}
async function newTask(){
  const j=await api('/v1/shared/task',{title:'移动端任务 '+new Date().toLocaleTimeString(),status:'open',source:'mobile'});
  log(JSON.stringify(j)); refreshShared();
}
async function refreshShared(){
  const j=await api('/v1/shared/snapshot');
  log('共享状态\\n'+JSON.stringify(j,null,2));
}
async function reconnect(){
  localStorage.removeItem('vx_session_id'); S.session_id='';
  const ses=await api('/v1/session/open',{device_id:S.device_id,enroll_secret:S.secret});
  S.session_id=ses.session_id||''; localStorage.setItem('vx_session_id',S.session_id);
  log('重连 '+JSON.stringify(ses)); heartbeat();
}
async function doRevoke(){
  if(!S.device_id)return;
  const j=await api('/v1/device/revoke',{device_id:S.device_id});
  localStorage.clear(); S={device_id:'',secret:'',session_id:''};
  log('已撤销 '+JSON.stringify(j));
}
refreshHost(); setInterval(refreshHost,15000);
(async function boot(){
  const q=new URLSearchParams(location.search);
  const auto=q.get('auto'); // ipad|iphone
  if(auto==='ipad'||auto==='iphone'){
    document.getElementById('platform').value=auto;
    document.getElementById('name').value=q.get('name')||('VELTRIX-'+auto);
  }
  if(S.device_id){ document.getElementById('name').value=S.device_id; heartbeat(); }
  if(q.get('autoenroll')==='1'){
    await enroll();
    await newTask();
    await macOpen('Finder');
    await reconnect();
    await refreshShared();
    log('autoenroll_done');
  }
})();
</script>
</body></html>
'''


class Handler(BaseHTTPRequestHandler):
    server_version = 'VeltrixOmniGateway/1.0'

    def _json(self, code: int, obj: dict):
        raw = json.dumps(obj, ensure_ascii=False, default=str).encode()
        self.send_response(code)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Access-Control-Allow-Headers', 'Content-Type, X-Veltrix-Session')
        self.send_header('Content-Length', str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def _body(self) -> dict:
        n = int(self.headers.get('Content-Length') or 0)
        if n <= 0:
            return {}
        try:
            return json.loads(self.rfile.read(n).decode() or '{}')
        except Exception:
            return {}

    def _html(self, html: str):
        raw = html.encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Access-Control-Allow-Methods', 'GET,POST,OPTIONS')
        self.send_header('Access-Control-Allow-Headers', 'Content-Type, X-Veltrix-Session')
        self.end_headers()

    def do_GET(self):
        path = urlparse(self.path).path
        if path in ('/', '/mobile', '/index.html'):
            return self._html(MOBILE_HTML)
        if path == '/v1/host/presence':
            from aos_omniverse_gateway import host_presence, status
            return self._json(200, {'ok': True, 'host': host_presence(), 'gateway': status()})
        if path == '/v1/shared/snapshot':
            from aos_omniverse_shared import snapshot
            return self._json(200, snapshot())
        if path == '/v1/health':
            return self._json(200, {'ok': True, 'service': 'omniverse-gateway'})
        return self._json(404, {'ok': False, 'error': 'not_found'})

    def do_POST(self):
        path = urlparse(self.path).path
        body = self._body()
        try:
            if path == '/v1/device/register':
                from aos_omniverse_gateway import register_device
                plat = (body.get('platform') or 'other').lower()
                # 从 UA 推断
                ua = (body.get('ua') or self.headers.get('User-Agent') or '').lower()
                if 'ipad' in ua:
                    plat = 'ipad'
                elif 'iphone' in ua:
                    plat = 'iphone'
                r = register_device(name=body.get('name') or plat, platform=plat,
                                   public_key_hint=(ua or '')[:120])
                # 记录物理 UA 证据
                r['ua'] = ua[:200]
                r['client_addr'] = self.client_address[0]
                return self._json(200, r)
            if path == '/v1/session/open':
                from aos_omniverse_gateway import open_session
                return self._json(200, open_session(body.get('device_id') or '', body.get('enroll_secret') or ''))
            if path == '/v1/device/heartbeat':
                from aos_omniverse_gateway import touch_device, pull_queue
                r = touch_device(
                    body.get('device_id') or '',
                    ua=body.get('ua') or '',
                    ip=self.client_address[0],
                )
                if r.get('ok'):
                    # 心跳顺带拉取 outbox（设备可展示成果）
                    r['outbox'] = pull_queue(body.get('device_id') or '', limit=5)
                return self._json(200 if r.get('ok') else 401, r)
            if path == '/v1/device/outbox/pull':
                from aos_omniverse_gateway import pull_queue
                return self._json(200, pull_queue(
                    body.get('device_id') or '', limit=int(body.get('limit') or 10)))
            if path == '/v1/device/outbox/ack':
                from aos_omniverse_gateway import ack_queue
                return self._json(200, ack_queue(
                    body.get('device_id') or '', body.get('queue_ids') or []))
            if path == '/v1/device/revoke':
                from aos_omniverse_gateway import revoke_device
                return self._json(200, revoke_device(body.get('device_id') or ''))
            if path == '/v1/mac/open_app':
                from aos_omniverse_computer import open_app
                return self._json(200, open_app(body.get('app') or ''))
            if path == '/v1/shared/task':
                from aos_omniverse_shared import upsert_task
                return self._json(200, upsert_task(
                    title=body.get('title') or 'task', status=body.get('status') or 'open',
                    source=body.get('source') or 'mobile', meta=body.get('meta')))
            if path == '/v1/dialog/append':
                from aos_omniverse_shared import append_dialog
                return self._json(200, append_dialog(
                    role=body.get('role') or 'user', text=body.get('text') or '',
                    client=body.get('client') or 'mobile'))
            if path == '/v1/nl':
                from aos_nexus import handle_nl
                text = body.get('text') or ''
                r = handle_nl(text, source='mobile', chat_id=body.get('device_id') or 'mobile')
                from aos_omniverse_shared import append_dialog, upsert_task
                append_dialog(role='user', text=text, client='mobile')
                append_dialog(role='assistant', text=(r.get('reply') or '')[:1500], client='mobile')
                return self._json(200, r)
        except Exception as e:
            return self._json(500, {'ok': False, 'error': str(e)[:300]})
        return self._json(404, {'ok': False, 'error': 'not_found'})

    def log_message(self, fmt, *args):
        return


def _ssl_wrap(httpd: ThreadingHTTPServer) -> bool:
    """可选 HTTPS：~/Veltrix-Workspace/aos/omniverse/certs/lan.{crt,key}"""
    import ssl
    certdir = ROOT / 'aos' / 'omniverse' / 'certs'
    crt, key = certdir / 'lan.crt', certdir / 'lan.key'
    if not (crt.is_file() and key.is_file()):
        return False
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(str(crt), str(key))
    httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
    return True


def start(*, host: str = '0.0.0.0', port: int = DEFAULT_PORT, background: bool = True,
          https_port: int = 8443) -> dict:
    httpd = ThreadingHTTPServer((host, port), Handler)
    ip = lan_ip()
    info = {
        'ok': True, 'host': host, 'port': port, 'lan_ip': ip,
        'urls': {
            'mobile': f'http://{ip}:{port}/',
            'health': f'http://{ip}:{port}/v1/health',
        },
        'bind_note': '私网 LAN；需设备与 Mac 同一 Wi-Fi；未暴露公网 SSH',
    }
    https_httpd = None
    try:
        https_httpd = ThreadingHTTPServer((host, https_port), Handler)
        if _ssl_wrap(https_httpd):
            info['https_port'] = https_port
            info['urls']['mobile_https'] = f'https://{ip}:{https_port}/'
            info['urls']['health_https'] = f'https://{ip}:{https_port}/v1/health'
        else:
            https_httpd.server_close()
            https_httpd = None
    except Exception as e:
        info['https_error'] = str(e)[:160]
        https_httpd = None

    STATUS.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    STATUS.write_text(json.dumps(info, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')

    def _run():
        if https_httpd is not None:
            threading.Thread(target=https_httpd.serve_forever, name='omniverse-gw-https', daemon=True).start()
        httpd.serve_forever()

    if background:
        t = threading.Thread(target=_run, name='omniverse-gw', daemon=True)
        t.start()
        PIDFILE.write_text(str(os.getpid()) + '\n', encoding='utf-8')
        info['thread'] = True
        return info
    info['blocking'] = True
    _run()
    return info


if __name__ == '__main__':
    print(json.dumps(start(background=False), ensure_ascii=False, indent=2))
