#!/usr/bin/env python3
"""VELTRIXOS 内核（vosd）—— 常驻任务内核，跨平台，零第三方依赖。

定位
----
`vos.py` 是**外壳/认知层**（面板、命令、Web 状态）；本文件是它缺的**内核**：
持久队列 + 工作线程 + 节点健康 + 熔断退避 + 本地 API + 服务化。

与既有系统的关系
----------------
  * Provider 调用一律走现有 `tri_ai`（→ `ai_hub`），不重写适配器、不读凭据；
  * 任务模型与 `tri_scheduler` 的步骤语义对齐（kind=provider/command、needs、隔离工作区）；
  * `kind=command` 用于测试与运维动作，不需要任何 AI 额度。

跨平台
------
  * 只用标准库；锁用 O_EXCL + PID 存活检测（不依赖 fcntl / msvcrt）；
  * 服务化支持 launchd / systemd(user) / Windows 计划任务三种形态；
  * 路径由 $VELTRIX_HOME 决定，默认 ~/Veltrix-Workspace。

用法
----
  python3 vos_kernel.py serve [--workers 2] [--port 8802]
  python3 vos_kernel.py submit --kind command --command "echo hi" [--priority 7]
  python3 vos_kernel.py submit --kind provider --provider deepseek --objective "..." --files a.py
  python3 vos_kernel.py ps | status | pause | resume | cancel --id <id>
  python3 vos_kernel.py install-service [--load] | uninstall-service
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Optional

from vos_queue import Job, Queue, default_home, iso, now

VERSION = "0.1.0"
BASE = Path(__file__).resolve().parent
HOSTNAME = socket.gethostname().split(".")[0]
PROVIDERS = ("cursor", "codex", "deepseek", "grok", "claude")


# --------------------------------------------------------------------------- #
# 进程锁（跨平台）
# --------------------------------------------------------------------------- #
class InstanceLock:
    """同一 home 只允许一个内核实例。O_EXCL 建锁 + PID 存活检测，不用 fcntl。"""

    def __init__(self, path: Path):
        self.path = path
        self.held = False

    def acquire(self) -> bool:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        for _ in range(2):
            try:
                fd = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
                os.write(fd, str(os.getpid()).encode())
                os.close(fd)
                self.held = True
                return True
            except FileExistsError:
                try:
                    pid = int(self.path.read_text().strip() or "0")
                except (OSError, ValueError):
                    pid = 0
                if pid and _pid_alive(pid):
                    return False
                try:
                    self.path.unlink()          # 残留锁：进程已死
                except OSError:
                    return False
        return False

    def release(self) -> None:
        if self.held:
            try:
                self.path.unlink()
            except OSError:
                pass
            self.held = False


def _pid_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except OSError:
        return False


# --------------------------------------------------------------------------- #
# 健康登记（节点/Provider 熔断）
# --------------------------------------------------------------------------- #
class Health:
    def __init__(self, cooldown_base: float = 30.0, cooldown_max: float = 600.0):
        self.lock = threading.Lock()
        self.rows: dict[str, dict] = {}
        self.cooldown_base = cooldown_base
        self.cooldown_max = cooldown_max

    def _row(self, key: str) -> dict:
        return self.rows.setdefault(key, {
            "ok": 0, "fail": 0, "streak": 0, "cooldown_until": 0.0,
            "last_error": "", "last_at": 0.0,
        })

    def ok(self, key: str) -> None:
        with self.lock:
            r = self._row(key)
            r["ok"] += 1
            r["streak"] = 0
            r["cooldown_until"] = 0.0
            r["last_at"] = now()

    def fail(self, key: str, error: str = "") -> None:
        with self.lock:
            r = self._row(key)
            r["fail"] += 1
            r["streak"] += 1
            r["last_error"] = (error or "")[:300]
            r["last_at"] = now()
            if r["streak"] >= 2:
                cool = min(self.cooldown_max,
                           self.cooldown_base * (2 ** (r["streak"] - 2)))
                r["cooldown_until"] = now() + cool

    def cooling(self, key: str) -> float:
        with self.lock:
            r = self._row(key)
            return max(0.0, r["cooldown_until"] - now())

    def snapshot(self) -> dict:
        with self.lock:
            return {k: dict(v) for k, v in self.rows.items()}


# --------------------------------------------------------------------------- #
# 内核
# --------------------------------------------------------------------------- #
class Kernel:
    def __init__(self, home: Optional[Path] = None, workers: int = 2,
                 poll: float = 0.5, port: int = 8802, log=print):
        self.home = Path(home) if home else default_home()
        self.dir = self.home / "reports" / "tri-ai" / "vos"
        self.dir.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.queue = Queue(self.home)
        self.health = Health()
        self.workers = max(1, int(workers))
        self.poll = poll
        self.port = port
        self.log = log
        self.lock = threading.RLock()
        self.stop_ev = threading.Event()
        self.threads: list[threading.Thread] = []
        self.instance = InstanceLock(self.dir / "kernel.lock")
        self.http: Optional[ThreadingHTTPServer] = None
        self.started_at = now()
        self.executed = 0
        self.failed_runs = 0

    # ------------------------------------------------------------- 生命周期
    def start(self, with_http: bool = True) -> bool:
        if not self.instance.acquire():
            self.log("已有内核实例在运行（kernel.lock 被占用），退出")
            return False
        fixed = self.queue.recover()
        if fixed:
            self.log(f"崩溃恢复：{fixed} 个 running 任务退回 pending")
        ingested = self.queue.ingest_spool()
        if ingested:
            self.log(f"接管 inbox 投递：{ingested} 个任务")
        self.queue.save()
        self.log(f"VELTRIXOS kernel v{VERSION} 启动  home={self.home} "
                 f"workers={self.workers} 队列 {self.queue.stats()}")
        for i in range(self.workers):
            t = threading.Thread(target=self._worker, name=f"vosw{i}",
                                 args=(f"{HOSTNAME}:{os.getpid()}:{i}",), daemon=True)
            t.start()
            self.threads.append(t)
        if with_http and self.port > 0:
            self._start_http()
        return True

    def shutdown(self, reason: str = "signal") -> None:
        self.stop_ev.set()
        self.queue.journal("shutdown", None, reason=reason)
        try:
            self.queue.save()
        except OSError:
            pass
        if self.http is not None:
            try:
                self.http.shutdown()
            except Exception:
                pass
        self.instance.release()

    def serve_forever(self) -> None:
        try:
            while not self.stop_ev.is_set():
                with self.lock:
                    if self.queue.ingest_spool():
                        self.queue.save()
                self._heartbeat()
                time.sleep(max(0.2, self.poll))
        except KeyboardInterrupt:
            pass
        finally:
            self.shutdown()

    def _heartbeat(self) -> None:
        doc = {"pid": os.getpid(), "host": HOSTNAME, "at": now(), "at_iso": iso(),
               "version": VERSION, "executed": self.executed, "port": self.port,
               "stats": self.queue.stats(), "health": self.health.snapshot()}
        path = self.dir / "kernel.json"
        tmp = path.with_name(path.name + ".tmp")
        try:
            tmp.write_text(json.dumps(doc, ensure_ascii=False), encoding="utf-8")
            os.replace(tmp, path)
        except OSError:
            pass

    # ------------------------------------------------------------- 执行
    def _worker(self, worker_id: str) -> None:
        while not self.stop_ev.is_set():
            job = None
            with self.lock:
                job = self.queue.claim(worker_id)
                if job is not None:
                    self.queue.save()
            if job is None:
                time.sleep(self.poll)
                continue
            try:
                exit_code, output = self._execute(job)
            except Exception as exc:                      # noqa: BLE001
                with self.lock:
                    self.queue.fail(job, repr(exc))
                    self.queue.save()
                self.failed_runs += 1
                continue
            with self.lock:
                if exit_code == 0:
                    self.queue.complete(job, output, exit_code)
                else:
                    self.queue.fail(job, output, exit_code)
                self.queue.save()
            if exit_code == 0:
                self.executed += 1
            else:
                self.failed_runs += 1

    def _execute(self, job: Job) -> tuple[int, str]:
        if job.kind == "command":
            return self._exec_command(job)
        return self._exec_provider(job)

    def _exec_command(self, job: Job) -> tuple[int, str]:
        cwd = job.project or str(self.home)
        proc = subprocess.run(job.command, shell=True, cwd=cwd, capture_output=True,
                              text=True, timeout=job.timeout)
        out = (proc.stdout or "") + (proc.stderr or "")
        return proc.returncode, out

    def _exec_provider(self, job: Job) -> tuple[int, str]:
        """调用现有 tri_ai（→ ai_hub），不碰凭据、不重写适配器。"""
        cool = self.health.cooling(job.provider)
        if cool > 0:
            return 75, f"provider {job.provider} 熔断中，{cool:.0f}s 后再试"
        sys.path.insert(0, str(BASE))
        try:
            import tri_ai  # noqa: PLC0415  （延迟导入：没装 AI 环境也能跑 command 任务）
        except Exception as exc:                          # noqa: BLE001
            return 78, f"tri_ai 不可用：{exc!r}"
        try:
            task = tri_ai.new_task(job.provider, job.objective, job.files,
                                   mode=job.mode, timeout=max(5, min(600, job.timeout)))
            task['project'] = job.project or None
            result = tri_ai.run_task(task)
            tri_ai.save_task(result)
            status = result.get('status', 'unknown')
            text = json.dumps({k: result.get(k) for k in
                               ('status', 'error', 'output', 'fallback', 'duration_ms')},
                              ensure_ascii=False)
            if status == 'completed':
                self.health.ok(job.provider)
                return 0, text
            if status == 'cancelled':
                return 130, text
            self.health.fail(job.provider, result.get('error', status))
            return 76, text
        except Exception as exc:                          # noqa: BLE001
            self.health.fail(job.provider, repr(exc))
            return 77, f"provider 执行异常：{exc!r}"

    # ------------------------------------------------------------- API
    def _start_http(self) -> None:
        kernel = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *a):                    # 静音
                pass

            def _send(self, code: int, doc) -> None:
                body = (doc if isinstance(doc, str) else
                        json.dumps(doc, ensure_ascii=False, indent=1)).encode()
                self.send_response(code)
                self.send_header("Content-Type",
                                 "application/json; charset=utf-8"
                                 if not isinstance(doc, str) else "text/plain; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_GET(self):                             # noqa: N802
                path, _, query = self.path.partition("?")
                q = dict(p.split("=", 1) for p in query.split("&") if "=" in p)
                if path == "/health":
                    return self._send(200, {"ok": True, "version": VERSION,
                                            "pid": os.getpid(), "host": HOSTNAME,
                                            "uptime_s": round(now() - kernel.started_at, 1),
                                            "stats": kernel.queue.stats(),
                                            "health": kernel.health.snapshot()})
                if path == "/jobs":
                    jobs = kernel.queue.list(state=q.get("state"),
                                             limit=int(q.get("limit", 100)))
                    return self._send(200, {"jobs": [j.to_dict() for j in jobs]})
                if path.startswith("/jobs/"):
                    job = kernel.queue.get(path.rsplit("/", 1)[-1])
                    return self._send(200, job.to_dict()) if job else self._send(404, {"error": "not found"})
                if path == "/metrics":
                    s = kernel.queue.stats()
                    lines = [f"vos_jobs_total {s['total']}"]
                    for state, n in s["by_state"].items():
                        lines.append(f'vos_jobs{{state="{state}"}} {n}')
                    lines.append(f"vos_executed_total {kernel.executed}")
                    lines.append(f"vos_failed_total {kernel.failed_runs}")
                    return self._send(200, "\n".join(lines) + "\n")
                return self._send(404, {"error": "unknown path"})

            def do_POST(self):                            # noqa: N802
                path = self.path.partition("?")[0]
                length = int(self.headers.get("Content-Length") or 0)
                raw = self.rfile.read(length) if length else b"{}"
                try:
                    body = json.loads(raw or b"{}")
                except ValueError:
                    return self._send(400, {"error": "bad json"})
                try:
                    if path == "/jobs":
                        job, created = kernel.queue.submit(
                            body.get("kind", "command"),
                            provider=body.get("provider", ""),
                            objective=body.get("objective", ""),
                            command=body.get("command", ""),
                            files=body.get("files") or [],
                            mode=body.get("mode", "read-only"),
                            timeout=int(body.get("timeout", 300)),
                            priority=int(body.get("priority", 5)),
                            needs=body.get("needs") or [],
                            dedupe_key=body.get("dedupe_key", ""),
                            project=body.get("project", ""),
                        )
                        with kernel.lock:
                            kernel.queue.save()
                        return self._send(200, {"job": job.to_dict(), "created": created})
                    if path in ("/pause", "/resume"):
                        with kernel.lock:
                            kernel.queue.pause() if path == "/pause" else kernel.queue.resume()
                            kernel.queue.save()
                        return self._send(200, {"paused": kernel.queue.paused})
                    if path.startswith("/jobs/") and path.endswith("/cancel"):
                        jid = path.split("/")[2]
                        with kernel.lock:
                            ok = kernel.queue.cancel(jid)
                            kernel.queue.save()
                        return self._send(200 if ok else 404, {"cancelled": ok})
                except (ValueError, TypeError) as exc:
                    return self._send(400, {"error": str(exc)})
                return self._send(404, {"error": "unknown path"})

        # 端口占用时自动顺延，避免和 vos web(8801) 之类冲突
        last = None
        for candidate in range(self.port, self.port + 8):
            try:
                srv = ThreadingHTTPServer(("127.0.0.1", candidate), Handler)
                self.http = srv
                self.port = candidate
                threading.Thread(target=srv.serve_forever, name="vos-http",
                                 daemon=True).start()
                self.log(f"API: http://127.0.0.1:{candidate}")
                return
            except OSError as exc:
                last = exc
        self.log(f"HTTP API 启动失败：{last}")


# --------------------------------------------------------------------------- #
# 客户端（供 vos 外壳 / 脚本调用）
# --------------------------------------------------------------------------- #
def api(port: int, path: str, method: str = "GET", body: Optional[dict] = None,
        timeout: float = 5.0):
    import urllib.request
    url = f"http://127.0.0.1:{port}{path}"
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        text = resp.read().decode()
        ctype = resp.headers.get("Content-Type", "")
    if "json" in ctype:
        return json.loads(text)
    try:                      # /metrics 之类是纯文本
        return json.loads(text)
    except ValueError:
        return text


# --------------------------------------------------------------------------- #
# 服务化（三平台）
# --------------------------------------------------------------------------- #
def _stable_python() -> str:
    """服务化时优先用系统自带解释器：内核只用标准库，避免绑死在某个运行时的私有路径上。"""
    for cand in ("/usr/bin/python3", "/usr/local/bin/python3",
                 shutil.which("python3") or ""):
        if cand and Path(cand).exists():
            try:
                out = subprocess.run([cand, "-c", "import sys;print(sys.version_info[:2])"],
                                     capture_output=True, text=True, timeout=5).stdout
                if out.strip().startswith("(3, ") and int(out.strip()[4]) >= 8:
                    return cand
            except (OSError, ValueError, subprocess.SubprocessError):
                continue
    return sys.executable or "python3"


def sync_runtime(home: Path) -> Path:
    """把内核同步到 $VELTRIX_HOME/runtime/ 再运行。

    原因：macOS 的 TCC 会拦住 launchd 进程读取 ~/Documents（受保护目录），
    而 ~/Veltrix-Workspace/runtime 不受限 —— 现有 vos web 服务也是这么跑的。
    """
    runtime = home / "runtime"
    runtime.mkdir(parents=True, exist_ok=True)
    for name in ("vos_kernel.py", "vos_queue.py"):
        src = BASE / name
        dst = runtime / name
        shutil.copy2(src, dst)
        os.chmod(dst, 0o644)
    return runtime / "vos_kernel.py"


def install_service(home: Path, port: int, load: bool = False) -> str:
    py = _stable_python()
    script = str(sync_runtime(home))
    if sys.platform == "darwin":
        path = Path.home() / "Library" / "LaunchAgents" / "local.veltrix.vosd.plist"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.veltrix.vosd</string>
  <key>ProgramArguments</key><array>
    <string>{py}</string><string>{script}</string>
    <string>--home</string><string>{home}</string>
    <string>serve</string><string>--port</string><string>{port}</string>
  </array>
  <key>EnvironmentVariables</key><dict>
    <key>VELTRIX_HOME</key><string>{home}</string>
  </dict>
  <key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>{home}/logs/vosd.log</string>
  <key>StandardErrorPath</key><string>{home}/logs/vosd.err</string>
</dict></plist>
""", encoding="utf-8")
        if load:
            subprocess.run(["launchctl", "unload", str(path)], capture_output=True)
            subprocess.run(["launchctl", "load", "-w", str(path)], capture_output=True)
        return str(path)
    if os.name == "nt":
        path = home / "configs" / "vosd-task.xml"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"""<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Triggers><LogonTrigger><Enabled>true</Enabled></LogonTrigger></Triggers>
  <Actions><Exec><Command>{py}</Command>
    <Arguments>"{script}" serve --port {port}</Arguments></Exec></Actions>
  <Settings><RestartOnFailure><Interval>PT1M</Interval><Count>999</Count></RestartOnFailure></Settings>
</Task>
""", encoding="utf-8")
        if load:
            subprocess.run(["schtasks", "/Create", "/TN", "VELTRIXOS", "/XML", str(path), "/F"],
                           capture_output=True)
        return str(path)
    # Linux / 其它 POSIX：systemd --user
    unit = Path.home() / ".config" / "systemd" / "user" / "veltrixos.service"
    unit.parent.mkdir(parents=True, exist_ok=True)
    unit.write_text(f"""[Unit]
Description=VELTRIXOS kernel
[Service]
ExecStart={py} {script} serve --port {port}
Environment=VELTRIX_HOME={home}
Restart=always
RestartSec=3
[Install]
WantedBy=default.target
""", encoding="utf-8")
    if load:
        subprocess.run(["systemctl", "--user", "daemon-reload"], capture_output=True)
        subprocess.run(["systemctl", "--user", "enable", "--now", "veltrixos"], capture_output=True)
    return str(unit)


# --------------------------------------------------------------------------- #
# CLI
# --------------------------------------------------------------------------- #
def _fmt_job(j: Job) -> str:
    age = int(now() - j.created_at)
    return (f"{j.id[:8]}  p{j.priority}  {j.state:<9} {j.kind:<8} "
            f"{(j.provider or j.command)[:34]:<34} {age:>5}s  try{j.attempts}")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="VELTRIXOS kernel (vosd)")
    ap.add_argument("--home", help="VELTRIX 工作区（默认 $VELTRIX_HOME 或 ~/Veltrix-Workspace）")
    sub = ap.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("serve", help="前台常驻运行内核")
    s.add_argument("--home", default=argparse.SUPPRESS, help=argparse.SUPPRESS)
    s.add_argument("--workers", type=int, default=2)
    s.add_argument("--port", type=int, default=8802)
    s.add_argument("--poll", type=float, default=0.5)
    s.add_argument("--no-http", action="store_true")

    sb = sub.add_parser("submit", help="提交任务")
    sb.add_argument("--kind", choices=["provider", "command"], default="command")
    sb.add_argument("--provider", choices=PROVIDERS)
    sb.add_argument("--objective", default="")
    sb.add_argument("--command", default="")
    sb.add_argument("--file", action="append", default=[])
    sb.add_argument("--mode", choices=["read-only", "workspace-write"], default="read-only")
    sb.add_argument("--timeout", type=int, default=300)
    sb.add_argument("--priority", type=int, default=5)
    sb.add_argument("--need", action="append", default=[])
    sb.add_argument("--dedupe", default="")
    sb.add_argument("--project", default="")

    sub.add_parser("ps", help="列出任务")
    sub.add_parser("status", help="内核与队列状态")
    sub.add_parser("pause")
    sub.add_parser("resume")
    c = sub.add_parser("cancel")
    c.add_argument("--id", required=True)

    isv = sub.add_parser("install-service")
    isv.add_argument("--port", type=int, default=8802)
    isv.add_argument("--load", action="store_true")
    sub.add_parser("uninstall-service")

    args = ap.parse_args(argv)
    home = Path(args.home) if args.home else default_home()

    if args.cmd == "serve":
        k = Kernel(home, workers=args.workers, poll=args.poll, port=args.port)
        if not k.start(with_http=not args.no_http):
            return 1
        for sig in (signal.SIGINT, signal.SIGTERM):
            try:
                signal.signal(sig, lambda *_: k.stop_ev.set())
            except (ValueError, OSError):
                pass
        k.serve_forever()
        return 0

    if args.cmd == "submit":
        q = Queue(home)
        job, created = q.submit(args.kind, provider=args.provider or "",
                                objective=args.objective, command=args.command,
                                files=args.file, mode=args.mode, timeout=args.timeout,
                                priority=args.priority, needs=args.need,
                                dedupe_key=args.dedupe, project=args.project)
        if created:
            q.enqueue_spool(job)
        print(json.dumps({"id": job.id, "created": created, "state": "pending",
                          "delivery": "spool"}, ensure_ascii=False))
        return 0

    if args.cmd == "ps":
        q = Queue(home)
        jobs = q.list()
        print(f"{'ID':<10}{'PRI':<5}{'STATE':<11}{'KIND':<10}{'任务':<36}{'年龄':>7}  尝试")
        for j in jobs:
            print(_fmt_job(j))
        if not jobs:
            print("（空）")
        return 0

    if args.cmd == "status":
        q = Queue(home)
        hb = q.dir / "kernel.json"
        alive = hb.exists() and (now() - json.loads(hb.read_text()).get("at", 0)) < 30
        print(json.dumps({"home": str(home), "kernel_alive": alive,
                          "stats": q.stats(), "paused": q.paused,
                          "heartbeat": json.loads(hb.read_text()) if hb.exists() else None},
                         ensure_ascii=False, indent=1))
        return 0

    if args.cmd in ("pause", "resume"):
        q = Queue(home)
        q.pause() if args.cmd == "pause" else q.resume()
        q.save()
        print(f"paused={q.paused}")
        return 0

    if args.cmd == "cancel":
        q = Queue(home)
        ok = q.cancel(args.id)
        q.save()
        print("cancelled" if ok else "not found / already finished")
        return 0 if ok else 1

    if args.cmd == "install-service":
        path = install_service(home, args.port, load=args.load)
        print(f"已写入 {path}" + ("（并已加载）" if args.load else "（未加载，加 --load 生效）"))
        return 0

    if args.cmd == "uninstall-service":
        targets = [Path.home() / "Library" / "LaunchAgents" / "local.veltrix.vosd.plist",
                   Path.home() / ".config" / "systemd" / "user" / "veltrixos.service",
                   home / "configs" / "vosd-task.xml"]
        for t in targets:
            if t.exists():
                if t.suffix == ".plist":
                    subprocess.run(["launchctl", "unload", str(t)], capture_output=True)
                t.unlink()
                print(f"已移除 {t}")
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main())
