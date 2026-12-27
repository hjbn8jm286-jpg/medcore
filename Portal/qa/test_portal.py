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

    def test_official_download_name_and_legacy_alias(self):
        official_name = "MedCore-1.2.3-4.zip"
        self.release["url"] = "https://getmedcore.com/downloads/" + official_name
        self.save()
        web = create_app().test_client()
        for locale in ("zh", "en"):
            self.assertIn('/downloads/' + official_name, web.get(f"/{locale}/download").text)
        for name in (official_name, self.package.name):
            with web.get("/downloads/" + name, headers={"Range": "bytes=0-2"}) as response:
                self.assertEqual(response.status_code, 206)
                self.assertEqual(response.data, self.package.read_bytes()[:3])
        self.release["public"] = False
        self.save()
        web = create_app().test_client()
        for name in (official_name, self.package.name):
            self.assertEqual(web.get("/downloads/" + name).status_code, 404)

    def test_platform_package_and_checksum(self):
        meta = {"name": "MedCore-Windows-test-x64.zip", "arch": "x64",
                "bytes": self.package.stat().st_size, "sha256": self.release["sha256"]}
        archive = self.root / meta["name"]
        archive.write_bytes(self.package.read_bytes())
        catalog = {"windows": {"version": "1.0.0", "build": 1, "notes": "发布",
                               "notes_en": "Published", "packages": [meta]}}
        (self.root / "platform-releases.json").write_text(json.dumps(catalog))
        web = create_app().test_client()
        self.assertIn(meta["sha256"], web.get("/en/download").text)
        with web.get("/downloads/" + archive.name) as response:
            self.assertEqual(response.data, self.package.read_bytes())
        self.assertEqual(web.get("/downloads/other-package.zip").status_code, 404)
        archive.write_bytes(b"." * meta["bytes"])
        with self.assertRaisesRegex(ValueError, "checksum"):
            create_app()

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
        self.assertEqual(response.headers["X-Frame-Options"], "DENY")
        self.assertIn("camera=()", response.headers["Permissions-Policy"])
        self.assertIn("includeSubDomains", response.headers["Strict-Transport-Security"])
        self.assertEqual(response.headers["Cross-Origin-Opener-Policy"], "same-origin")
        self.assertEqual(response.headers["X-Robots-Tag"], "noindex, nofollow")
        self.assertIn("Secure", response.headers["Set-Cookie"])
        self.assertIn("no-store", response.headers["Cache-Control"])

    def test_robots_and_security_txt(self):
        web = create_app().test_client()
        robots = web.get("/robots.txt").get_data(as_text=True)
        self.assertNotIn("/admin", robots)
        self.assertNotIn("/auth/", robots)
        self.assertIn("Sitemap: https://portal.example.com/sitemap.xml", robots)
        sec = web.get("/.well-known/security.txt")
        self.assertEqual(sec.status_code, 200)
        body = sec.get_data(as_text=True)
        self.assertIn("Contact: mailto:", body)
        self.assertIn("Expires:", body)
        self.assertIn("Canonical: https://portal.example.com/.well-known/security.txt", body)

    def test_r2_download_origin_override(self):
        with patch.dict(os.environ, {"PORTAL_DOWNLOAD_ORIGIN": "https://dl.getmedcore.com"}):
            web = create_app().test_client()
            html = web.get("/zh/download").get_data(as_text=True)
            self.assertIn("https://dl.getmedcore.com/" + self.package.name, html)
        with patch.dict(os.environ, {"PORTAL_DOWNLOAD_ORIGIN": "https://evil.example"}):
            with self.assertRaisesRegex(ValueError, "PORTAL_DOWNLOAD_ORIGIN"):
                create_app()


if __name__ == "__main__":
    unittest.main()
