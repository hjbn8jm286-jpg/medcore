"""Small, deterministic checks for the public release, rendered languages and web session."""

import hashlib
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app import create_app, read_catalog


class PortalTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.package = self.root / "MedCore-1.2.3-4-universal.zip"
        self.package.write_bytes(b"fixture for checksum validation")
        self.manifest = self.root / "releases.json"
        self.release = dict(
            version="1.2.3",
            build=4,
            architectures="universal",
            format="zip",
            minimum_macos="14.0",
            published="2026-01-01",
            notes="测试",
            notes_en="Test",
            sha256=hashlib.sha256(self.package.read_bytes()).hexdigest(),
        )
        self.save()
        env = patch.dict(
            os.environ,
            dict(
                PORTAL_SECRET="x" * 48,
                PORTAL_ORIGIN="https://portal.example.com",
                PORTAL_API="http://127.0.0.1:1",
                PORTAL_DB=str(self.root / "portal.sqlite"),
                PORTAL_RELEASES=str(self.manifest),
                PORTAL_DOWNLOADS=str(self.root),
            ),
            clear=True,
        )
        env.start()
        self.addCleanup(env.stop)

    def save(self):
        self.manifest.write_text(json.dumps([self.release]))

    def test_rejects_checksum_change(self):
        self.package.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "checksum"):
            read_catalog(self.manifest, self.root)

    def test_rejects_missing_installer(self):
        self.package.unlink()
        with self.assertRaisesRegex(ValueError, "Missing"):
            create_app()

    def test_rejects_ambiguous_visibility(self):
        self.release["public"] = "false"
        self.save()
        with self.assertRaisesRegex(ValueError, "visibility"):
            create_app()

    def test_withdrawn_resource(self):
        self.release["public"] = False
        self.save()
        web = create_app().test_client()
        self.assertEqual(web.get("/downloads/" + self.package.name).status_code, 404)
        self.assertNotIn(
            self.package.name, web.get("/en/download").get_data(as_text=True)
        )

    def test_sitemap(self):
        web = create_app().test_client()
        sitemap = web.get("/sitemap.xml").get_data(as_text=True)
        self.assertEqual(sitemap.count("<loc>"), 22)
        self.assertIn("/zh/practice", sitemap)
        self.assertNotIn("/admin", sitemap)

    def test_anonymous_admin_redirect(self):
        response = create_app().test_client().get("/en/admin")
        self.assertEqual(response.location, "/en/account")

    def test_normal_form_origin_policy(self):
        response = create_app().test_client().get("/en/account")
        self.assertEqual(response.headers["Referrer-Policy"], "same-origin")
        self.assertIn("Secure", response.headers["Set-Cookie"])
        self.assertIn("no-store", response.headers["Cache-Control"])


if __name__ == "__main__":
    unittest.main()
