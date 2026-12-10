#!/usr/bin/env python3
"""VELTRIXOS 内核自测（纯标准库，不调用任何 AI Provider）。

    python3 -m unittest discover -s tests -v
"""
from __future__ import annotations

import json
import os
import socket
import sys
import tempfile
import time
import unittest
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BASE))

import vos_kernel  # noqa: E402
from vos_queue import Queue  # noqa: E402


def free_port() -> int:
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


class TmpHome(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.home = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()


class TestQueue(TmpHome):
    def test_submit_and_persist(self):
        q = Queue(self.home)
        job, created = q.submit("command", command="echo hi", priority=7)
        self.assertTrue(created)
        q.save()
        q2 = Queue(self.home)
        got = q2.get(job.id)
        self.assertIsNotNone(got)
        self.assertEqual(got.command, "echo hi")
        self.assertEqual(got.priority, 7)

    def test_dedupe_returns_same_job(self):
        q = Queue(self.home)
        a, created_a = q.submit("command", command="echo a", dedupe_key="same")
        b, created_b = q.submit("command", command="echo b", dedupe_key="same")
        self.assertTrue(created_a)
        self.assertFalse(created_b)
        self.assertEqual(a.id, b.id)

    def test_dependencies_gate_claiming(self):
        q = Queue(self.home)
        a, _ = q.submit("command", command="echo A")
        b, _ = q.submit("command", command="echo B", needs=[a.id])
        first = q.claim("w1")
        self.assertEqual(first.id, a.id)
        self.assertIsNone(q.claim("w2"))          # B 依赖未完成
        q.complete(a, "ok")
        second = q.claim("w2")
        self.assertEqual(second.id, b.id)

    def test_retry_then_fail(self):
        q = Queue(self.home, max_attempts=2)
        job, _ = q.submit("command", command="false")
        q.claim("w1")
        q.fail(job, "boom")
        self.assertEqual(job.state, "pending")
        self.assertGreater(job.next_run_at, time.time())
        job.next_run_at = 0                        # 跳过退避等待
        q.claim("w1")
        q.fail(job, "boom again")
        self.assertEqual(job.state, "failed")

    def test_pause_blocks_claim(self):
        q = Queue(self.home)
        q.submit("command", command="echo x")
        q.pause("test")
        self.assertIsNone(q.claim("w1"))
        q.resume()
        self.assertIsNotNone(q.claim("w1"))

    def test_crash_recovery(self):
        q = Queue(self.home)
        job, _ = q.submit("command", command="sleep 1")
        q.claim("dead-worker")
        q.save()
        q2 = Queue(self.home)
        fixed = q2.recover()
        self.assertEqual(fixed, 1)
        self.assertEqual(q2.get(job.id).state, "pending")


class TestKernel(TmpHome):
    def _kernel(self, workers=1, port=0) -> vos_kernel.Kernel:
        k = vos_kernel.Kernel(self.home, workers=workers, poll=0.05, port=port,
                              log=lambda *a: None)
        self.assertTrue(k.start(with_http=port > 0))
        return k

    def _wait(self, k, job_id, timeout=8.0):
        end = time.time() + timeout
        while time.time() < end:
            with k.lock:
                job = k.queue.get(job_id)
            if job and job.state in ("completed", "failed", "cancelled"):
                return job
            time.sleep(0.05)
        self.fail("任务超时未完成")

    def test_command_job_runs(self):
        k = self._kernel()
        try:
            with k.lock:
                job, _ = k.queue.submit("command", command="echo hello-veltrixos")
                k.queue.save()
            done = self._wait(k, job.id)
            self.assertEqual(done.state, "completed")
            self.assertIn("hello-veltrixos", done.output)
        finally:
            k.shutdown()

    def test_failing_command_retries(self):
        k = self._kernel()
        try:
            with k.lock:
                job, _ = k.queue.submit("command", command="exit 3")
                job.max_attempts = 1
                k.queue.save()
            done = self._wait(k, job.id)
            self.assertEqual(done.state, "failed")
            self.assertEqual(done.exit_code, 3)
        finally:
            k.shutdown()

    def test_spool_delivery_when_daemon_down(self):
        """内核没起时投递到 inbox；内核启动后应自动接管并执行。"""
        q = Queue(self.home)
        job, created = q.submit("command", command="echo from-spool")
        self.assertTrue(created)
        q.enqueue_spool(job)
        k = self._kernel()
        try:
            done = self._wait(k, job.id)
            self.assertEqual(done.state, "completed")
            self.assertIn("from-spool", done.output)
        finally:
            k.shutdown()

    def test_second_instance_refused(self):
        k = self._kernel()
        try:
            k2 = vos_kernel.Kernel(self.home, workers=1, port=0, log=lambda *a: None)
            self.assertFalse(k2.start(with_http=False))
        finally:
            k.shutdown()
        # 释放后可以再次启动
        k3 = vos_kernel.Kernel(self.home, workers=1, port=0, log=lambda *a: None)
        self.assertTrue(k3.start(with_http=False))
        k3.shutdown()

    def test_http_api(self):
        port = free_port()
        k = self._kernel(port=port)
        try:
            health = vos_kernel.api(port, "/health")
            self.assertTrue(health["ok"])
            resp = vos_kernel.api(port, "/jobs", "POST",
                                  {"kind": "command", "command": "echo api-ok"})
            job_id = resp["job"]["id"]
            self._wait(k, job_id)
            listing = vos_kernel.api(port, "/jobs")
            self.assertTrue(any(j["id"] == job_id for j in listing["jobs"]))
            one = vos_kernel.api(port, f"/jobs/{job_id}")
            self.assertEqual(one["state"], "completed")
            metrics = vos_kernel.api(port, "/metrics")
            self.assertIn("vos_jobs_total", metrics)
        finally:
            k.shutdown()


if __name__ == "__main__":
    unittest.main(verbosity=2)
