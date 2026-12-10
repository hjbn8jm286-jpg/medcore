#!/usr/bin/env python3
"""VOS Shell —— VELTRIX 的操作系统外壳（终端 UI，零依赖，可在任意 Linux/macOS 运行）。

  vos                 # 启动面板
  vos --once          # 只渲染一次（测试用）
  vos status          # 纯文本状态

设计：这是「认知层」的入口，不是内核。显示七系统、三 AI、任务、备份的真实状态，
按 `:` 进入命令模式，命令会被路由到对应的 Python 模块。
"""
import argparse
import json
import os
import subprocess
import sys
import time
from pathlib import Path

BASE = Path(__file__).resolve().parent
PY = sys.executable or 'python3'
NODES = ('mac', 'windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch')

# ANSI
def c(code, text):
    return '\033[%sm%s\033[0m' % (code, text)


def _run(script, args, timeout=120):
    try:
        result = subprocess.run([PY, str(BASE / script)] + args,
                                capture_output=True, text=True, timeout=timeout)
        return json.loads(result.stdout or '{}')
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}


def snapshot(hub=None):
    """拉取四块真实状态；hub 指定时从中心节点（Mac）取，保证跨设备一致。"""
    if hub:
        try:
            result = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', hub,
                                     '%s %s status' % (PY, str(BASE / 'vos.py'))],
                                    capture_output=True, text=True, timeout=60)
            remote = json.loads(result.stdout or '{}')
            if remote:
                return remote
        except (OSError, ValueError, subprocess.SubprocessError):
            pass
    feed = read_feed()
    if feed:
        return feed
    data = {}
    try:
        status = _run('pool.py', ['status'], timeout=60)
        data['nodes'] = {'online': status.get('online'), 'total': status.get('total')}
    except Exception:
        data['nodes'] = {}
    try:
        probe = Path.home() / '.dsh' / 'ai-probe.json'
        cache = json.loads(probe.read_text(encoding='utf-8')) if probe.is_file() else {}
        data['ai'] = {name: cache.get(name, {}).get('usable') for name in ('codex', 'deepseek', 'claude')}
    except Exception:
        data['ai'] = {}
    try:
        verify = _run('phoenix.py', ['verify', '--tag', 'daily'], timeout=60)
        data['backup'] = {'ok': verify.get('ok'), 'files': verify.get('files')}
    except Exception:
        data['backup'] = {}
    try:
        cycles = _run('autonomy.py', ['status'], timeout=30)
        data['autonomy'] = {'cycles': cycles.get('cycles')}
    except Exception:
        data['autonomy'] = {}
    data['kernel'] = kernel_state()
    return data


VOS_DIR = Path.home() / 'Veltrix-Workspace' / 'reports' / 'tri-ai' / 'vos'


def kernel_state():
    """VELTRIXOS 内核（vosd）状态：读心跳与队列快照，纯文件、不依赖进程在跑。"""
    try:
        hb_path = VOS_DIR / 'kernel.json'
        st_path = VOS_DIR / 'state.json'
        hb = json.loads(hb_path.read_text(encoding='utf-8')) if hb_path.is_file() else {}
        st = json.loads(st_path.read_text(encoding='utf-8')) if st_path.is_file() else {}
        alive = bool(hb) and (time.time() - float(hb.get('at') or 0)) < 30
        if alive:                      # 心跳新鲜还不够，得确认那个 PID 真的活着
            try:
                os.kill(int(hb.get('pid') or 0), 0)
            except (OSError, ValueError):
                alive = False
        by_state = {}
        for job in st.get('jobs', []):
            by_state[job.get('state')] = by_state.get(job.get('state'), 0) + 1
        return {'alive': alive, 'pid': hb.get('pid'), 'paused': bool(st.get('paused')),
                'by_state': by_state,
                'pending': by_state.get('pending', 0) + by_state.get('running', 0),
                'total': len(st.get('jobs', []))}
    except Exception:
        return {'alive': False}


def render(data, width=72):
    lines = []
    title = ' VOS 6.0 · VELTRIX Cognitive OS '
    lines.append(c('1;36', '╔' + '═' * (width - 2) + '╗'))
    lines.append(c('1;36', '║') + c('1;37', title.center(width - 2)) + c('1;36', '║'))
    lines.append(c('1;36', '╠' + '═' * (width - 2) + '╣'))

    nodes = data.get('nodes') or {}
    online, total = nodes.get('online'), nodes.get('total')
    if online is None:
        node_line = ' 节点   ?'
    else:
        mark = c('32', '●') if online == total else c('33', '◐')
        node_line = ' 节点   %s %s / %s 在线' % (mark, online, total)
    lines.append(_row(node_line, width))

    kern = data.get('kernel') or {}
    if kern:
        if kern.get('alive'):
            mark = c('33', '◐') if kern.get('paused') else c('32', '●')
            kern_line = ' 内核   %s vosd 运行中  队列 %s 待处理 / %s 总任务' % (
                mark, kern.get('pending', 0), kern.get('total', 0))
        else:
            kern_line = ' 内核   %s vosd 未运行' % c('31', '○')
        lines.append(_row(kern_line, width))

    ai = data.get('ai') or {}
    parts = []
    for name in ('codex', 'deepseek', 'claude'):
        usable = ai.get(name)
        if usable is True:
            parts.append(c('32', name + ' ✓'))
        elif usable is False:
            parts.append(c('31', name + ' ✗'))
        else:
            parts.append(c('90', name + ' ?'))
    lines.append(_row(' 三 AI  ' + '   '.join(parts), width))

    backup = data.get('backup') or {}
    if backup.get('ok') is True:
        b_line = ' 备份   %s %s 文件' % (c('32', '✓'), backup.get('files'))
    elif backup.get('ok') is False:
        b_line = ' 备份   %s 校验失败' % c('31', '✗')
    else:
        b_line = ' 备份   ' + c('90', '未知')
    lines.append(_row(b_line, width))

    auto = data.get('autonomy') or {}
    lines.append(_row(' 闭环   %s 轮已完成' % c('36', str(auto.get('cycles', '?'))), width))

    lines.append(c('1;36', '╠' + '═' * (width - 2) + '╣'))
    lines.append(_row(c('90', ' : 命令   q 退出   r 刷新'), width))
    lines.append(c('1;36', '╚' + '═' * (width - 2) + '╝'))
    return '\n'.join(lines)


def _row(text, width):
    # 粗略按可见宽度补齐（忽略 ANSI 序列）
    import re
    visible = re.sub(r'\033\[[0-9;]*m', '', text)
    pad = max(0, width - 2 - len(visible))
    return c('1;36', '║') + text + ' ' * pad + c('1;36', '║')


def command(line):
    """命令路由：用户输入 -> 对应模块。返回 (输出, 是否退出)。"""
    parts = line.strip().split()
    if not parts:
        return '', False
    cmd = parts[0].lower()
    if cmd in ('q', 'quit', 'exit'):
        return '', True
    routes = {
        'status': ('pool.py', ['status']),
        'cycle': ('autonomy.py', ['cycle', '--auto']),
        'backup': ('phoenix.py', ['backup', '--tag', 'daily']),
        'verify': ('phoenix.py', ['verify', '--tag', 'daily']),
        'monitor': ('phoenix.py', ['monitor']),
        'modules': ('modules.py', ['list']),
        'medcore': ('medcore.py', ['stats']),
        'help': (None, None),
    }
    if cmd == 'help':
        return ('命令: status / cycle / backup / verify / monitor / modules / medcore / q', False)
    if cmd not in routes:
        return ('未知命令: ' + cmd + '（输入 help 看列表）', False)
    script, args = routes[cmd]
    out = _run(script, args, timeout=240)
    if not out:
        return ('命令执行失败或无输出', False)
    text = json.dumps(out, ensure_ascii=False, indent=2)
    return (text[:1400], False)


def interactive():
    import curses
    def loop(stdscr):
        curses.curs_set(0)
        stdscr.nodelay(True)
        data = snapshot()
        buf = ''
        message = ''
        last = 0
        while True:
            stdscr.erase()
            height, width = stdscr.getmaxyx()
            art = render(data, min(width - 1, 72))
            for index, line in enumerate(art.splitlines()):
                if index < height - 4:
                    stdscr.addstr(index, 0, line[:width - 1])
            prompt = 'vos> ' + buf
            stdscr.addstr(height - 2, 0, prompt[:width - 1])
            if message:
                stdscr.addstr(height - 1, 0, message.splitlines()[0][:width - 1])
            stdscr.refresh()
            key = stdscr.getch()
            if key == -1:
                time.sleep(0.05)
                if time.time() - last > 15:
                    data = snapshot()
                    last = time.time()
                continue
            if key in (ord('q'), 27):
                break
            if key == ord('r'):
                data = snapshot()
                message = '已刷新'
                continue
            if key in (curses.KEY_ENTER, 10, 13):
                if buf.strip():
                    message, quit_now = command(buf)
                    buf = ''
                    if quit_now:
                        break
                    data = snapshot()
                continue
            if key in (curses.KEY_BACKSPACE, 127, 8):
                buf = buf[:-1]
                continue
            if 32 <= key <= 126:
                buf += chr(key)
    curses.wrapper(loop)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', nargs='?', default='run')
    parser.add_argument('--once', action='store_true')
    parser.add_argument('--hub', help='中心节点 ssh 别名（非本机运行时指定，如 mac）')
    parser.add_argument('--port', type=int, default=8800)
    a = parser.parse_args(argv)
    if a.action == 'status':
        print(json.dumps(snapshot(a.hub), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'push-status':
        print(json.dumps(push_status(), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'web':
        web(a.port, a.hub)
        return 0
    if a.action == 'run':
        if a.once:
            print(render(snapshot(a.hub)))
            return 0
        try:
            interactive()
        except Exception as exc:
            print('交互模式失败：%s（回退到单次渲染）' % exc, file=sys.stderr)
            print(render(snapshot(a.hub)))
        return 0
    print('未知动作：' + a.action, file=sys.stderr)
    return 2




PAGE = """<!doctype html><html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>VOS 6.0</title>
<style>
:root{--bg:#0b0f14;--fg:#d7e3ee;--dim:#5b6b7a;--ok:#3ddc97;--bad:#ff5c5c;--acc:#4aa8ff}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);
font:14px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;padding:18px;max-width:720px;margin:0 auto}
h1{font-size:15px;letter-spacing:.18em;color:var(--acc);margin:0 0 14px}
.card{border:1px solid #1d2733;border-radius:10px;padding:12px 14px;margin-bottom:10px}
.row{display:flex;justify-content:space-between;padding:5px 0}
.k{color:var(--dim)}
.tabs{display:flex;gap:8px;margin-bottom:10px}
.tab{padding:6px 14px;border:1px solid #1d2733;border-radius:8px;cursor:pointer;color:var(--dim)}
.tab.on{color:var(--acc);border-color:var(--acc)}
.hide{display:none}
.entry{display:flex;justify-content:space-between;padding:6px 0;border-bottom:1px solid #131a23;cursor:pointer}
.entry:hover{color:var(--acc)}
.dir{color:var(--acc)}.ok{color:var(--ok)}.bad{color:var(--bad)}.dim{color:var(--dim)}
input{width:100%;background:#111823;border:1px solid #1d2733;color:var(--fg);
padding:10px;border-radius:8px;font:inherit;margin-top:8px}
pre{white-space:pre-wrap;word-break:break-all;color:var(--dim);font-size:12px;margin:8px 0 0}
</style></head><body>
<h1>VOS 6.0 · VELTRIX</h1>
<div class="tabs">
<span class="tab on" data-t="dash">状态</span>
<span class="tab" data-t="files">文件</span>
<span class="tab" data-t="term">终端</span>
<span class="tab" data-t="apps">应用</span>
<span class="tab" data-t="dir">调度</span>
<span class="tab" data-t="tasks">任务</span>
</div>
<div class="card" id="status"><div class="dim">加载中…</div></div>
<div class="card">
  <div class="k" style="margin-bottom:6px">七系统（逐台真实可达）</div>
  <div id="nodes" class="dim">加载中…</div>
</div>
<div class="card hide" id="term">
  <div class="k">VOS 终端（命令路由到模块，非裸 shell）</div>
  <input id="tcmd" placeholder="status / cycle / backup / verify / monitor / modules / medcore / factory / help">
  <pre id="tout"></pre>
</div>
<div class="card hide" id="apps">
  <div class="row"><span class="k">七系统应用</span><span id="acount" class="dim">-</span></div>
  <div id="alist" class="dim">加载中…</div>
</div>
<div class="card hide" id="tasks">
  <div class="k" style="margin-bottom:6px">开发任务总览</div>
  <div id="taskres" class="dim">加载中…</div>
  <button onclick="runSelftest()" style="margin-top:10px">运行自测</button>
  <pre id="selftest"></pre>
</div>
<div class="card hide" id="dir">
  <div class="k" style="margin-bottom:6px">Resource Director</div>
  <div id="dirres" class="dim">加载中…</div>
  <pre id="dirhist"></pre>
</div>
<div class="card hide" id="files">
  <div class="row"><span class="k">路径</span><span id="fpath" class="dim">-</span></div>
  <div id="flist" class="dim">加载中…</div>
  <pre id="fview" class="hide"></pre>
</div>
<div class="card">
  <div class="k">命令</div>
  <input id="cmd" placeholder="status / cycle / backup / monitor / medcore / help">
  <pre id="out"></pre>
</div>
<script>
const s=document.getElementById('status'),o=document.getElementById('out');
async function pull(){
  try{
    const r=await fetch('/api/status');const d=await r.json();
    const n=d.nodes||{},ai=d.ai||{},b=d.backup||{},a=d.autonomy||{};
    const dot=(v)=>v===true?'<span class=ok>●</span>':(v===false?'<span class=bad>●</span>':'<span class=dim>●</span>');
    s.innerHTML=`<div class="row"><span class="k">节点</span><span>${dot(n.online===n.total&&n.online!=null)} ${n.online??'?'} / ${n.total??'?'}</span></div>
    <div class="row"><span class="k">Codex</span><span>${dot(ai.codex)}</span></div>
    <div class="row"><span class="k">DeepSeek</span><span>${dot(ai.deepseek)}</span></div>
    <div class="row"><span class="k">Claude</span><span>${dot(ai.claude)}</span></div>
    <div class="row"><span class="k">备份</span><span>${b.ok?'<span class=ok>✓</span> '+(b.files??'')+' 文件':'<span class=bad>✗</span>'}</span></div>
    <div class="row"><span class="k">闭环</span><span>${a.cycles??'?'} 轮</span></div>`;
  }catch(e){s.innerHTML='<div class="bad">无法连接</div>'}
}
document.getElementById('cmd').addEventListener('keydown',async e=>{
  if(e.key!=='Enter')return;
  const cmd=e.target.value.trim();if(!cmd)return;e.target.value='';
  o.textContent='执行 '+cmd+' …';
  try{const r=await fetch('/api/command',{method:'POST',body:JSON.stringify({cmd})});
  const d=await r.json();o.textContent=JSON.stringify(d.result||d,null,2).slice(0,3000);}
  catch(err){o.textContent='失败: '+err}
  pull();
});
document.getElementById('tcmd').addEventListener('keydown',async e=>{
  if(e.key!=='Enter')return;
  const cmd=e.target.value.trim(); if(!cmd)return; e.target.value='';
  const out=document.getElementById('tout'); out.textContent='> '+cmd+'\n执行中…';
  try{
    const r=await fetch('/api/command',{method:'POST',body:JSON.stringify({cmd})});
    const d=await r.json();
    out.textContent='> '+cmd+'\n'+(typeof d.result==='string'?d.result:JSON.stringify(d.result,null,2)).slice(0,4000);
  }catch(err){out.textContent='> '+cmd+'\nfailed: '+err}
});
async function loadApps(){
  const r=await fetch('/api/apps'); const d=await r.json();
  document.getElementById('acount').textContent=(d.count||0)+' 个';
  const l=document.getElementById('alist'); l.innerHTML='';
  (d.apps||[]).forEach(a=>{
    const row=document.createElement('div'); row.className='entry';
    row.innerHTML=`<span>${a.name}</span><span class="dim">${a.node}</span>`;
    row.onclick=async()=>{
      row.style.opacity=.5;
      const r2=await fetch('/api/launch',{method:'POST',body:JSON.stringify({name:a.name})});
      const d2=await r2.json();
      row.querySelector('.dim').textContent=(d2.ok?'✓ ':'✗ ')+(d2.status||d2.reason||d2.error||'');
      row.style.opacity=1;
    };
    l.appendChild(row);
  });
}
let cur=null;
async function ls(path){
  const r=await fetch('/api/fs'+(path?'?path='+encodeURIComponent(path):''));
  const d=await r.json();
  if(d.error){document.getElementById('flist').textContent=d.error;return}
  cur=d.path; document.getElementById('fpath').textContent=d.path;
  document.getElementById('fview').classList.add('hide');
  const l=document.getElementById('flist'); l.innerHTML='';
  const up=document.createElement('div'); up.className='entry'; up.innerHTML='<span>..</span>';
  up.onclick=()=>ls(d.path.split('/').slice(0,-1).join('/')||d.path); l.appendChild(up);
  d.entries.forEach(e=>{
    const row=document.createElement('div'); row.className='entry';
    row.innerHTML=`<span class="${e.dir?'dir':''}">${e.name}${e.dir?'/':''}</span><span class="dim">${e.dir?'':(e.size+' B')}</span>`;
    row.onclick=()=>{ if(e.dir) ls(cur+'/'+e.name); else readFile(cur+'/'+e.name); };
    l.appendChild(row);
  });
}
async function readFile(path){
  const r=await fetch('/api/file?path='+encodeURIComponent(path));
  const d=await r.json();
  const v=document.getElementById('fview');
  v.textContent=d.error?d.error:(d.text||'').slice(0,6000);
  v.classList.remove('hide');
}
document.querySelectorAll('.tab').forEach(t=>t.onclick=()=>{
  document.querySelectorAll('.tab').forEach(x=>x.classList.remove('on'));
  t.classList.add('on');
  const show=t.dataset.t==='files';
  document.getElementById('status').classList.toggle('hide',show);
  document.getElementById('files').classList.toggle('hide',!show);
  const t=t.dataset.t;
  document.getElementById('term').classList.toggle('hide',t!=='term');
  document.getElementById('apps').classList.toggle('hide',t!=='apps');
  if(t==='files'&&!cur) ls();
  if(t==='apps'&&!document.getElementById('alist').dataset.done){ loadApps(); document.getElementById('alist').dataset.done='1'; }
  document.getElementById('dir').classList.toggle('hide',t!=='dir');
  document.getElementById('tasks').classList.toggle('hide',t!=='tasks');
  if(t==='dir') loadDirector();
  if(t==='tasks') loadTasks();
});
async function loadTasks(){
  try{
    const r=await fetch('/api/tasks'); const d=await r.json();
    const inv=d.inventory||{}, q=d.queue||{};
    const flow=inv.flow||{}, states=flow.states||{}, fac=inv.factory||{}, auto=inv.autonomy||{};
    document.getElementById('taskres').innerHTML=`
      <div class="row"><span class="k">Flow 任务</span><span>${flow.total??'?'}（${Object.entries(states).map(([k,v])=>k+':'+v).join(' ')||'-'}）</span></div>
      <div class="row"><span class="k">工厂项目</span><span>${fac.total??'?'}</span></div>
      <div class="row"><span class="k">自主闭环</span><span>${auto.cycles??'?'} 轮｜最近 verify: ${auto.last_ok===true?'✅':(auto.last_ok===false?'❌':'?')}</span></div>
      <div class="row"><span class="k">待处理</span><span>${q.count??0} 项</span></div>`;
  }catch(e){ document.getElementById('taskres').textContent='无法读取任务'; }
}
async function runSelftest(){
  const box=document.getElementById('selftest'); box.textContent='运行中…（约 30 秒）';
  try{
    const r=await fetch('/api/selftest'); const d=await r.json();
    if(d.error){ box.textContent=d.error; return; }
    box.textContent=`${d.passed} pass / ${d.failed} fail / ${d.skipped} skip\n`+
      (d.results||[]).map(x=>`${x.status==='pass'?'✅':(x.status==='skip'?'⏭️':'❌')} ${x.name}  ${x.note||''}`).join('\n');
  }catch(e){ box.textContent='自测失败: '+e; }
}
async function loadDirector(){
  try{
    const r=await fetch('/api/director'); const d=await r.json();
    const p=d.pressure||{}, dk=d.disk||{}, ld=d.load||{};
    const col=p.level==='ok'?'ok':(p.level==='warn'?'':'bad');
    document.getElementById('dirres').innerHTML=`
      <div class="row"><span class="k">内存压力</span><span class="${col}">${p.level||'?'}</span></div>
      <div class="row"><span class="k">详情</span><span class="dim">${p.reason||''}</span></div>
      <div class="row"><span class="k">磁盘</span><span>${dk.free_gb??'?'} / ${dk.total_gb??'?'} GB (${dk.free_percent??'?'}%)</span></div>
      <div class="row"><span class="k">负载</span><span>${ld['1m']??'?'} / ${ld['5m']??'?'} / ${ld['15m']??'?'}</span></div>
      <div class="row"><span class="k">在线</span><span>${d.online??'?'} / ${d.total??'?'}</span></div>`;
    const box=document.createElement('div');
    (d.nodes||[]).forEach(n=>{
      const row=document.createElement('div'); row.className='entry';
      const lease = n.protected ? `<span class="ok">租约 ${n.lease_owner} (${Math.round((n.lease_remaining||0)/60)}m)</span>` : '<span class="dim">-</span>';
      row.innerHTML=`<span>${n.online?'<span class=ok>●</span>':'<span class=dim>○</span>'} ${n.node} <span class="dim">${n.layer}</span></span>${lease}`;
      box.appendChild(row);
    });
    document.getElementById('dirres').appendChild(box);
    const h=(d.history||[]).slice(-6).map(x=>`${x.at||''} ${x.action} ${x.node||''}`).join('\n');
    document.getElementById('dirhist').textContent=h?('历史：\n'+h):'';
  }catch(e){ document.getElementById('dirres').textContent='无法读取调度状态'; }
}
async function loadNodes(){
  try{
    const r=await fetch('/api/nodes'); const d=await r.json();
    const box=document.getElementById('nodes'); box.innerHTML='';
    (d.nodes||[]).forEach(n=>{
      const row=document.createElement('div'); row.className='entry';
      const dot=n.online?'<span class=ok>●</span>':'<span class=bad>●</span>';
      row.innerHTML=`<span>${dot} ${n.node} <span class="dim">${n.family}</span></span>`;
      const right=document.createElement('span');
      if(n.online){ right.className='dim'; right.textContent='在线'; }
      else if(n.is_vm){
        const b=document.createElement('button');
        b.textContent='启动'; b.style.padding='3px 10px'; b.style.fontSize='11px';
        b.onclick=async()=>{
          b.disabled=true; b.textContent='启动中…';
          const r2=await fetch('/api/power',{method:'POST',body:JSON.stringify({node:n.node})});
          const d2=await r2.json();
          b.textContent = d2.ok ? '已发送' : (d2.reason || d2.error || '失败');
          setTimeout(loadNodes, 8000);
        };
        right.appendChild(b);
      } else { right.className='dim'; right.textContent='离线'; }
      row.appendChild(right);
      box.appendChild(row);
    });
  }catch(e){ document.getElementById('nodes').textContent='无法读取节点'; }
}
pull();loadNodes();setInterval(pull,10000);setInterval(loadNodes,20000);
</script></body></html>"""


ALLOWED_ROOTS = [Path.home() / 'Veltrix-Workspace',
                 Path.home() / 'Documents/ChatGPT/MedCore/Veltrix-Bridge',
                 Path('/tmp')]


FEED_PATH = '/tmp/vos-status.json'


def push_status(nodes=('ubuntu', 'fedora', 'opensuse', 'arch', 'macos-vm')):
    """Mac 侧：把当前状态写到本地文件，再 scp 到各 VM（VM 无需能连 Mac）。"""
    doc = snapshot()
    doc['pushed_at'] = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
    local = Path('/tmp/veltrix-status.json')
    local.write_text(json.dumps(doc, ensure_ascii=False), encoding='utf-8')
    results = []
    for node in nodes:
        proc = subprocess.run(['scp', '-q', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8',
                               str(local), node + ':' + FEED_PATH],
                              capture_output=True, text=True, timeout=40)
        results.append({'node': node, 'ok': proc.returncode == 0,
                        'error': (proc.stderr or '')[:80] if proc.returncode else ''})
    return {'pushed_at': doc['pushed_at'], 'results': results}


def read_feed(path=FEED_PATH):
    target = Path(path)
    if not target.is_file():
        return None
    try:
        return json.loads(target.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return None


FAMILY = {'mac': 'darwin', 'macos-vm': 'darwin', 'windows': 'win',
          'ubuntu': 'linux', 'fedora': 'linux', 'opensuse': 'linux', 'arch': 'linux'}
VM_NODES = ('windows', 'macos-vm', 'ubuntu', 'fedora', 'opensuse', 'arch')


def node_status():
    """逐节点真实可达性（SSH echo），不读缓存。"""
    rows = []
    for node in FAMILY:
        r = _run('nodes.py', ['exec', '--node', node, '--command', 'echo NODE_OK'], timeout=25)
        online = r.get('status') == 'completed' and 'NODE_OK' in (r.get('output') or '')
        rows.append({'node': node, 'family': FAMILY[node], 'online': online,
                     'is_vm': node in VM_NODES})
    return {'nodes': rows, 'online': sum(1 for r in rows if r['online']), 'total': len(rows)}


def power_on(node, wait_seconds=120):
    """上电一台 VM。以 SSH 实测可达为准，不信启动命令的返回值。"""
    if node not in VM_NODES:
        return {'ok': False, 'error': '不是可管理的虚拟机：' + node}
    if node == 'windows':
        return {'node': node, 'ok': False, 'manual': True,
                'note': 'Parallels Standard 不支持 CLI 启动，请在 Parallels 里手动启动 Windows'}
    if node == 'macos-vm':
        return {'node': node, 'ok': False, 'manual': True,
                'note': 'VirtualBuddy 无 CLI，请在 VirtualBuddy 里手动启动'}
    started = _run('pool.py', ['start', '--node', node, '--apply'], timeout=180) or {}
    deadline = time.time() + wait_seconds
    while time.time() < deadline:
        probe = _run('nodes.py', ['exec', '--node', node, '--command', 'echo PWR_OK'], timeout=20)
        if probe.get('status') == 'completed' and 'PWR_OK' in (probe.get('output') or ''):
            return {'node': node, 'ok': True, 'reachable': True,
                    'method': started.get('method'), 'note': 'SSH 已验证可达'}
        time.sleep(5)
    return {'node': node, 'ok': False, 'reachable': False,
            'method': started.get('method'),
            'reason': ('启动命令返回：' + str(started.get('clicked') or started.get('reason') or '失败')),
            'note': '%d 秒内 SSH 未可达' % wait_seconds}


def app_list(limit=200):
    path = Path.home() / 'Veltrix-Workspace' / 'apps' / 'registry.json'
    if not path.is_file():
        return {'count': 0, 'apps': [], 'note': '尚未建立应用注册表'}
    doc = json.loads(path.read_text(encoding='utf-8'))
    return {'count': doc.get('count', len(doc.get('apps', []))),
            'apps': doc.get('apps', [])[:limit]}


def app_launch(name, ai='claude'):
    """经 aiops 权限闸门启动（不是直接调 portal）。"""
    out = _run('aiops.py', ['launch', '--app', name, '--ai', ai], timeout=90)
    return out or {'ok': False, 'error': '启动失败或无输出'}


def _resolve_safe(path):
    """只允许访问白名单根目录下的路径，解析 .. 与符号链接后校验。"""
    try:
        target = Path(path or str(ALLOWED_ROOTS[0])).expanduser().resolve()
    except (OSError, RuntimeError):
        raise ValueError('路径无效')
    for root in ALLOWED_ROOTS:
        try:
            target.relative_to(root.resolve())
            return target
        except (ValueError, OSError):
            continue
    raise ValueError('越界访问被拒绝：' + str(path))


def fs_list(path=None):
    target = _resolve_safe(path)
    if not target.is_dir():
        raise ValueError('不是目录：' + str(target))
    rows = []
    for entry in sorted(target.iterdir(), key=lambda p: (not p.is_dir(), p.name.lower()))[:300]:
        try:
            size = entry.stat().st_size if entry.is_file() else 0
        except OSError:
            size = 0
        rows.append({'name': entry.name, 'dir': entry.is_dir(), 'size': size})
    return {'path': str(target), 'roots': [str(r) for r in ALLOWED_ROOTS], 'entries': rows}


def fs_read(path, limit=200000):
    target = _resolve_safe(path)
    if not target.is_file():
        raise ValueError('不是文件：' + str(target))
    if target.stat().st_size > limit:
        raise ValueError('文件过大（>%d 字节）' % limit)
    try:
        return {'path': str(target), 'text': target.read_text(encoding='utf-8', errors='replace')[:limit]}
    except OSError as exc:
        raise ValueError(str(exc)[:120])


def web(port=8800, hub=None):
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    import threading
    state = {'snapshot': snapshot(hub)}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def _send(self, code, body, ctype='application/json; charset=utf-8'):
            data = body.encode('utf-8')
            self.send_response(code)
            self.send_header('Content-Type', ctype)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if self.path.startswith('/api/status'):
                state['snapshot'] = snapshot(hub)
                self._send(200, json.dumps(state['snapshot'], ensure_ascii=False))
            elif self.path.startswith('/api/tasks'):
                out = _run('orchestrator.py', ['inventory'], timeout=180)
                q = _run('orchestrator.py', ['queue'], timeout=120)
                self._send(200, json.dumps({'inventory': out or {}, 'queue': q or {}}, ensure_ascii=False))
            elif self.path.startswith('/api/selftest'):
                out = _run('selftest.py', ['run', '--fast'], timeout=180)
                self._send(200, json.dumps(out or {'error': '自测未返回'}, ensure_ascii=False))
            elif self.path.startswith('/api/director'):
                out = _run('standby.py', ['director'], timeout=120)
                self._send(200, json.dumps(out or {'error': '无法读取'}, ensure_ascii=False))
            elif self.path.startswith('/api/nodes'):
                self._send(200, json.dumps(node_status(), ensure_ascii=False))
            elif self.path.startswith('/api/apps'):
                self._send(200, json.dumps(app_list(), ensure_ascii=False))
            elif self.path.startswith('/api/fs'):
                from urllib.parse import urlparse, parse_qs
                query = parse_qs(urlparse(self.path).query)
                try:
                    self._send(200, json.dumps(fs_list((query.get('path') or [None])[0]),
                                               ensure_ascii=False))
                except ValueError as exc:
                    self._send(400, json.dumps({'error': str(exc)}, ensure_ascii=False))
            elif self.path.startswith('/api/file'):
                from urllib.parse import urlparse, parse_qs
                query = parse_qs(urlparse(self.path).query)
                try:
                    self._send(200, json.dumps(fs_read((query.get('path') or [''])[0]),
                                               ensure_ascii=False))
                except ValueError as exc:
                    self._send(400, json.dumps({'error': str(exc)}, ensure_ascii=False))
            elif self.path in ('/', '/index.html'):
                self._send(200, PAGE, 'text/html; charset=utf-8')
            else:
                self._send(404, '{"error":"not found"}')

        def do_POST(self):
            if self.path.startswith('/api/power'):
                length = int(self.headers.get('Content-Length') or 0)
                try:
                    payload = json.loads(self.rfile.read(length) or b'{}')
                except ValueError:
                    payload = {}
                self._send(200, json.dumps(power_on(payload.get('node') or ''), ensure_ascii=False))
                return
            if self.path.startswith('/api/launch'):
                length = int(self.headers.get('Content-Length') or 0)
                try:
                    payload = json.loads(self.rfile.read(length) or b'{}')
                except ValueError:
                    payload = {}
                result = app_launch(payload.get('name') or '', payload.get('ai') or 'claude')
                self._send(200, json.dumps(result, ensure_ascii=False))
                return
            if not self.path.startswith('/api/command'):
                self._send(404, '{"error":"not found"}')
                return
            length = int(self.headers.get('Content-Length') or 0)
            try:
                payload = json.loads(self.rfile.read(length) or b'{}')
                cmd = payload.get('cmd') or ''
            except ValueError:
                cmd = ''
            result, _ = command(cmd)
            self._send(200, json.dumps({'cmd': cmd, 'result': result}, ensure_ascii=False))

    server = ThreadingHTTPServer(('127.0.0.1', port), Handler)  # 多线程：避免自测请求自己时死锁
    print('VOS web -> http://127.0.0.1:%d' % port)
    threading.Timer(1.0, lambda: None).start()
    server.serve_forever()


if __name__ == '__main__':
    raise SystemExit(main())
