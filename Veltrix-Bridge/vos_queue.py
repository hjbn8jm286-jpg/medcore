#!/usr/bin/env python3
"""VELTRIXOS 持久任务队列。

设计目标（跨平台、可崩溃恢复、零第三方依赖）：
  * 状态落盘用「原子替换」（os.replace），任何时刻被 kill 都不会留下半个文件；
  * journal.jsonl 只追加，作为审计/回放旁路，不参与主状态判定；
  * 任务状态机 pending → running → completed/failed/cancelled，失败按指数退避重试；
  * 依赖：needs 里全部 completed 才允许被领取；
  * 去重：dedupe_key 相同且仍活跃时直接复用，避免重复提交。

存储位置：$VELTRIX_HOME/reports/tri-ai/vos/（默认 ~/Veltrix-Workspace）
"""
from __future__ import annotations

import json
import os
import time
import uuid
from dataclasses import dataclass, field, asdict
from pathlib import Path
from typing import Any, Iterable, Optional

ACTIVE_STATES = ("pending", "running")
FINAL_STATES = ("completed", "failed", "cancelled")
OUTPUT_TAIL = 8 * 1024


def default_home() -> Path:
    return Path(os.environ.get("VELTRIX_HOME") or (Path.home() / "Veltrix-Workspace"))


def now() -> float:
    return time.time()


def iso(ts: Optional[float] = None) -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime(ts if ts else now()))


@dataclass
class Job:
    id: str
    kind: str                      # provider | command
    state: str = "pending"
    priority: int = 5
    provider: str = ""
    objective: str = ""
    command: str = ""
    files: list = field(default_factory=list)
    mode: str = "read-only"
    timeout: int = 300
    needs: list = field(default_factory=list)
    dedupe_key: str = ""
    project: str = ""
    attempts: int = 0
    max_attempts: int = 3
    next_run_at: float = 0.0
    created_at: float = field(default_factory=now)
    started_at: float = 0.0
    finished_at: float = 0.0
    worker: str = ""
    exit_code: Optional[int] = None
    output: str = ""
    error: str = ""
    meta: dict = field(default_factory=dict)

    def to_dict(self) -> dict:
        return asdict(self)

    @classmethod
    def from_dict(cls, d: dict) -> "Job":
        known = {f for f in cls.__dataclass_fields__}
        return cls(**{k: v for k, v in d.items() if k in known})

    @property
    def active(self) -> bool:
        return self.state in ACTIVE_STATES


class Queue:
    """单文件状态 + 原子替换；线程安全由调用方（Kernel）加锁保证。"""

    def __init__(self, home: Optional[Path] = None, max_attempts: int = 3):
        self.home = Path(home) if home else default_home()
        self.dir = self.home / "reports" / "tri-ai" / "vos"
        self.dir.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.state_path = self.dir / "state.json"
        self.journal_path = self.dir / "journal.jsonl"
        self.spool_dir = self.dir / "inbox"
        self.spool_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.max_attempts = max_attempts
        self.jobs: dict[str, Job] = {}
        self.paused = False
        self.paused_reason = ""
        self.started_at = now()
        self._load()

    # ------------------------------------------------------------------ 持久化
    def _load(self) -> None:
        if not self.state_path.exists():
            return
        try:
            doc = json.loads(self.state_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            # 状态损坏：留档后从空队列启动，绝不静默丢数据
            try:
                self.state_path.replace(self.state_path.with_suffix(".corrupt.json"))
            except OSError:
                pass
            return
        self.paused = bool(doc.get("paused"))
        self.paused_reason = doc.get("paused_reason", "")
        for d in doc.get("jobs", []):
            try:
                job = Job.from_dict(d)
            except TypeError:
                continue
            self.jobs[job.id] = job

    def save(self) -> None:
        doc = {
            "version": 1,
            "saved_at": iso(),
            "paused": self.paused,
            "paused_reason": self.paused_reason,
            "jobs": [j.to_dict() for j in self.jobs.values()],
        }
        tmp = self.state_path.with_name(self.state_path.name + ".%s.tmp" % uuid.uuid4().hex)
        tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=1), encoding="utf-8")
        os.replace(tmp, self.state_path)
        try:
            os.chmod(self.state_path, 0o600)
        except OSError:
            pass

    def journal(self, event: str, job: Optional[Job] = None, **extra: Any) -> None:
        rec = {"ts": now(), "at": iso(), "event": event, "pid": os.getpid()}
        if job is not None:
            rec["job"] = job.id
            rec["state"] = job.state
        rec.update(extra)
        try:
            with self.journal_path.open("a", encoding="utf-8") as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
        except OSError:
            pass

    # ------------------------------------------------------------------ 提交/查询
    def submit(self, kind: str, *, provider: str = "", objective: str = "",
               command: str = "", files: Optional[Iterable[str]] = None,
               mode: str = "read-only", timeout: int = 300, priority: int = 5,
               needs: Optional[Iterable[str]] = None, dedupe_key: str = "",
               project: str = "", meta: Optional[dict] = None) -> tuple[Job, bool]:
        """返回 (job, created)；dedupe_key 命中活跃任务时 created=False。"""
        if kind not in ("provider", "command"):
            raise ValueError("kind 只支持 provider / command")
        if priority < 0 or priority > 9:
            raise ValueError("priority 取值 0-9")
        if dedupe_key:
            for job in self.jobs.values():
                if job.dedupe_key == dedupe_key and job.active:
                    return job, False
        job = Job(
            id=uuid.uuid4().hex,
            kind=kind,
            provider=provider,
            objective=objective,
            command=command,
            files=list(files or []),
            mode=mode,
            timeout=int(timeout),
            priority=int(priority),
            needs=list(needs or []),
            dedupe_key=dedupe_key,
            project=project,
            max_attempts=self.max_attempts,
            meta=dict(meta or {}),
        )
        self.jobs[job.id] = job
        self.journal("submit", job, kind=kind)
        return job, True

    def enqueue_spool(self, job: Job) -> Path:
        """把任务投到 inbox/，由内核统一 ingest —— 多进程安全的唯一入口。"""
        path = self.spool_dir / (job.id + ".json")
        tmp = path.with_name(path.name + ".tmp")
        tmp.write_text(json.dumps(job.to_dict(), ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, path)
        return path

    def ingest_spool(self) -> int:
        """内核独占调用：把 inbox 里的任务并入状态，返回并入数量。"""
        added = 0
        for path in sorted(self.spool_dir.glob("*.json")):
            try:
                d = json.loads(path.read_text(encoding="utf-8"))
                job = Job.from_dict(d)
            except (OSError, ValueError, TypeError):
                try:
                    path.unlink()          # 坏投递：丢弃，避免卡住队头
                except OSError:
                    pass
                continue
            exists = job.id in self.jobs
            if not exists and job.dedupe_key:
                for other in self.jobs.values():
                    if other.dedupe_key == job.dedupe_key and other.active:
                        exists = True      # 去重命中，丢弃这次投递
                        break
            if not exists:
                self.jobs[job.id] = job
                self.journal("ingest", job)
                added += 1
            try:
                path.unlink()
            except OSError:
                pass
        return added

    def get(self, job_id: str) -> Optional[Job]:
        return self.jobs.get(job_id)

    def list(self, state: Optional[str] = None, limit: int = 200) -> list[Job]:
        jobs = list(self.jobs.values())
        if state:
            jobs = [j for j in jobs if j.state == state]
        jobs.sort(key=lambda j: (-j.priority, j.created_at))
        return jobs[:limit]

    def stats(self) -> dict:
        out: dict[str, int] = {}
        for j in self.jobs.values():
            out[j.state] = out.get(j.state, 0) + 1
        return {
            "total": len(self.jobs),
            "by_state": out,
            "paused": self.paused,
            "uptime_s": round(now() - self.started_at, 1),
        }

    # ------------------------------------------------------------------ 调度
    def _deps_done(self, job: Job) -> bool:
        for dep in job.needs:
            parent = self.jobs.get(dep)
            if parent is None or parent.state != "completed":
                return False
        return True

    def claim(self, worker: str) -> Optional[Job]:
        """领取一个可执行任务：依赖满足、已到重试时间、按优先级+先来后到。"""
        if self.paused:
            return None
        t = now()
        ready = [j for j in self.jobs.values()
                 if j.state == "pending" and j.next_run_at <= t and self._deps_done(j)]
        if not ready:
            return None
        ready.sort(key=lambda j: (-j.priority, j.created_at))
        job = ready[0]
        job.state = "running"
        job.started_at = t
        job.worker = worker
        job.attempts += 1
        self.journal("claim", job, worker=worker, attempt=job.attempts)
        return job

    def complete(self, job: Job, output: str = "", exit_code: int = 0) -> Job:
        job.state = "completed"
        job.finished_at = now()
        job.exit_code = exit_code
        job.output = (output or "")[-OUTPUT_TAIL:]
        job.error = ""
        self.journal("complete", job, exit_code=exit_code)
        return job

    def fail(self, job: Job, error: str, exit_code: Optional[int] = 1) -> Job:
        job.error = (error or "")[-OUTPUT_TAIL:]
        job.exit_code = exit_code
        job.finished_at = now()
        if job.attempts < job.max_attempts:
            job.state = "pending"
            job.next_run_at = now() + min(300.0, 2.0 ** job.attempts * 5.0)
            self.journal("retry", job, error=job.error[:300], next_in=job.next_run_at - now())
        else:
            job.state = "failed"
            self.journal("fail", job, error=job.error[:300])
        return job

    def cancel(self, job_id: str) -> bool:
        job = self.jobs.get(job_id)
        if job is None or job.state in FINAL_STATES:
            return False
        job.state = "cancelled"
        job.finished_at = now()
        self.journal("cancel", job)
        return True

    def pause(self, reason: str = "manual") -> None:
        self.paused = True
        self.paused_reason = reason
        self.journal("pause", None, reason=reason)

    def resume(self) -> None:
        self.paused = False
        self.paused_reason = ""
        self.journal("resume", None)

    # ------------------------------------------------------------------ 恢复
    def recover(self) -> int:
        """进程重启后，把「running 但 worker 已死」的任务退回 pending。"""
        fixed = 0
        for job in self.jobs.values():
            if job.state != "running":
                continue
            job.state = "pending"
            job.worker = ""
            job.next_run_at = now()
            fixed += 1
            self.journal("recover", job, why="worker_lost")
        if fixed:
            self.save()
        return fixed
