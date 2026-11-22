import hashlib
import json
import os
from pathlib import Path
import secrets
import tempfile
import time
import unittest
from unittest.mock import patch
import uuid

folder = tempfile.TemporaryDirectory()
os.environ.setdefault("MEDCORE_AUTH_SECRET", secrets.token_hex(32))
os.environ.setdefault("MEDCORE_AUTH_DB", folder.name + "/accounts.sqlite")
import account
import automatic_review as review


class AdvisoryReviewTest(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.TemporaryDirectory()
        self.addCleanup(self.root.cleanup)
        p = Path(self.root.name)
        p.joinpath("key").write_text("synthetic-key-only")
        self.text = "骨骼肌收缩会牵拉骨，参与关节运动。"
        p.joinpath("evidence").write_bytes(json.dumps({
            "schemaVersion": 1,
            "excerpts": [{
                "id": "fixture-a", "editionID": "9787524700302", "textbook": "测试教材",
                "chapter": "第一章", "locator": "第12页 · 运动", "page": 12, "text": self.text,
            }],
        }, ensure_ascii=False).encode())
        self.override = patch.dict(os.environ, {
            "MEDCORE_DEEPSEEK_REVIEW": "1",
            "MEDCORE_DEEPSEEK_EVIDENCE_FILE": str(p / "evidence"),
            "MEDCORE_DEEPSEEK_EVIDENCE_SHA256": hashlib.sha256(p.joinpath("evidence").read_bytes()).hexdigest(),
            "MEDCORE_DEEPSEEK_API_KEY_FILE": str(p / "key"),
        })
        self.override.start()
        self.addCleanup(self.override.stop)
        self.app = account.app
        self.http = self.app.test_client()
        self.cli = self.app.test_cli_runner()
        self.first = self.headers()
        self.second = self.headers()
        nonce = "字".join(uuid.uuid4().hex[i:i+4] for i in range(0, 32, 4))
        self.payload = dict(kind="question", source="测试来源仅给人工", rights=True, content={
            "textbook": "测试教材", "catalogEditionID": "9787524700302", "chapter": "第一章",
            "prompt": "骨骼肌收缩参与关节运动吗？" + nonce,
            "options": ["正确", "错误"], "answer": 0, "explanation": "骨骼肌收缩牵拉骨。"
        })
        self.result = dict(answer="supported", explanation="supported", chapter="supported",
                           evidence=[{"id": "fixture-a", "quote": self.text}])

    def headers(self):
        with self.app.app_context():
            user = uuid.uuid4().hex
            account.db().execute("INSERT INTO accounts(id,created) VALUES(?,0)", (user,))
            token = account.session(user).json["accessToken"]
        return {"Authorization": "Bearer " + token}

    def post(self, **extra):
        return self.http.post("/v1/contributions", headers=self.first, json=dict(self.payload, **extra))

    def get(self, ident):
        return self.http.get(f"/v1/contributions/{ident}/revision", headers=self.first).json

    def process(self, count=1):
        result = self.cli.invoke(args=["process-ai-reviews", "--limit", str(count)])
        self.assertEqual(result.exit_code, 0, str(result.exception))
        return result.output

    def test_opt_in_dedup_receipt_and_grounded_review_is_not_publication(self):
        self.assertEqual(self.http.get("/v1/contributions/ai-review-capability").status_code, 401)
        self.assertEqual(self.http.get("/v1/contributions/ai-review-capability", headers=self.first).json, {"enabled": True})
        self.assertEqual(self.post(deepseekReview="true").status_code, 400)
        resp = self.post(deepseekReview=True)
        self.assertEqual(resp.status_code, 201)
        q = resp.json
        self.assertEqual(q["aiReview"], {"state": "queued"})
        self.assertEqual(self.post(deepseekReview=True).json, q)
        self.assertEqual(self.http.post("/v1/contributions", headers=self.second,
                                        json=dict(self.payload, deepseekReview=True)).status_code, 409)

        with patch("automatic_review.call_provider", return_value=self.result) as provider:
            self.assertIn("Processed 1", self.process())
            self.assertIn("Processed 0", self.process())
        provider.assert_called_once()
        _, fields, excerpts = provider.call_args.args
        self.assertEqual(set(fields), {"prompt", "explanation", "kind", "options", "answerIndices"})
        self.assertEqual([e.id for e in excerpts], ["fixture-a"])
        self.assertNotIn(self.payload["source"], str(fields))
        visible = self.get(q["id"])
        self.assertEqual(visible["state"], "pending")
        self.assertEqual(visible["aiReview"]["verdict"], "suggest_approve")
        self.assertEqual(visible["aiReview"]["citations"], [
            {"editionID": "9787524700302", "chapter": "第一章", "locator": "第12页 · 运动", "page": 12},
        ])
        self.assertEqual(self.http.get(f"/v1/contributions/{q['id']}/revision", headers=self.second).status_code, 404)
        self.assertFalse(any(x["id"] == q["id"] for x in self.http.get("/v1/contributions/mine", headers=self.second).json))
        self.assertEqual(self.http.get("/v1/textbooks/fictional/catalog").status_code, 404)
        self.assertEqual(self.post(deepseekReview=True).json["id"], q["id"])

    def test_manual_without_opt_in_and_without_exact_evidence(self):
        q = self.post().json
        self.assertNotIn("aiReview", self.get(q["id"]))
        self.assertNotIn("aiReview", self.post(deepseekReview=True).json)
        self.payload["content"]["prompt"] += "第二条"
        self.payload["content"]["catalogEditionID"] = "wrong-edition"
        q2 = self.post(deepseekReview=True).json
        with patch("automatic_review.call_provider") as provider:
            self.assertIn("Processed 1", self.process())
        provider.assert_not_called()
        self.assertEqual(self.get(q2["id"])["aiReview"]["state"], "manual_review")

    def test_private_signals_and_unverified_citations_fail_closed(self):
        self.payload["content"]["explanation"] += " 联系方式：fixture@example.test"
        q = self.post(deepseekReview=True).json
        with patch("automatic_review.call_provider") as provider:
            self.process()
        provider.assert_not_called()
        self.assertEqual(self.get(q["id"])["aiReview"]["verdict"], "manual_review")
        self.payload["content"]["prompt"] += "变体"
        self.payload["content"]["explanation"] = "骨骼肌收缩可牵拉骨。"
        q2 = self.post(deepseekReview=True).json
        fabricated = dict(self.result, evidence=[{"id": "forged", "quote": self.text}])
        with patch("automatic_review.call_provider", return_value=fabricated):
            self.process()
        invalid = self.get(q2["id"])["aiReview"]
        self.assertEqual(invalid["verdict"], "manual_review")
        self.assertEqual(invalid["citations"], [])
        self.assertNotIn("forged", str(invalid))

    def test_revision_needs_fresh_consent_and_human_decision_wins(self):
        q = self.post(deepseekReview=True).json
        ident = q["id"]
        result = self.cli.invoke(args=["review-submission", ident, "request-changes",
                                       "--reviewer", "审核员", "--reason", "补充解析"])
        self.assertEqual(result.exit_code, 0, str(result.exception))
        self.assertEqual(self.get(ident)["aiReview"]["state"], "manual_review")
        response = self.http.post(f"/v1/contributions/{ident}/revision", headers=self.first, json={
            "rights": True, "source": "修订来源", "revision": 1, "explanation": "新增骨骼肌解析",
        })
        self.assertEqual(response.status_code, 200)
        self.assertNotIn("aiReview", response.json)
        with patch("automatic_review.call_provider") as provider:
            self.assertIn("Processed 0", self.process())
        provider.assert_not_called()
        self.assertNotIn("aiReview", self.get(ident))

    def test_config_hash_mismatch_is_disabled(self):
        with patch.dict(os.environ, {"MEDCORE_DEEPSEEK_EVIDENCE_SHA256": "0"*64}):
            self.assertEqual(self.http.get("/v1/contributions/ai-review-capability", headers=self.first).json, {"enabled": False})
            q = self.post(deepseekReview=True).json
            self.assertEqual(q["aiReview"]["state"], "manual_review")
            self.assertEqual(q["state"], "pending")


    def test_worker_rechecks_duplicates_and_enforces_daily_budget(self):
        q = self.post(deepseekReview=True).json
        with self.app.app_context():
            db = account.db()
            db.execute("INSERT INTO corpus SELECT kind,fingerprint FROM submissions WHERE id=?", (q["id"],))
            current = db.execute("SELECT sent FROM submission_ai_usage WHERE day=?", (int(time.time())//86400,)).fetchone()
        with patch("automatic_review.call_provider") as provider:
            self.process()
        provider.assert_not_called()
        self.assertIn("相同", self.get(q["id"])["aiReview"]["reason"])
        self.payload["content"]["prompt"] += "预算测试"
        q2 = self.post(deepseekReview=True).json
        self.payload["content"]["prompt"] += "另一个预算测试"
        q3 = self.post(deepseekReview=True).json
        with patch.dict(os.environ, {"MEDCORE_DEEPSEEK_DAILY_LIMIT": str((current[0] if current else 0)+1)}):
            with patch("automatic_review.call_provider", return_value=self.result) as provider:
                self.assertIn("Processed 2", self.process(2))
            provider.assert_called_once()
        self.assertEqual(self.get(q2["id"])["aiReview"]["state"], "completed")
        self.assertIn("额度", self.get(q3["id"])["aiReview"]["reason"])

    def test_provider_timeout_is_not_retried_and_reason_is_sanitized(self):
        q = self.post(deepseekReview=True).json
        with patch("automatic_review.call_provider", side_effect=TimeoutError("secret echo")) as provider:
            self.process()
            self.process()
        provider.assert_called_once()
        job = self.get(q["id"])["aiReview"]
        self.assertEqual(job["state"], "manual_review")
        self.assertNotIn("secret echo", str(job))
        self.assertEqual(self.get(q["id"])["state"], "pending")
