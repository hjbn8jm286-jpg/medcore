"""`setting()` 的密钥来源规则：支持 *_FILE，拒绝同时提供明文与文件。"""
import os
import tempfile
import unittest
from unittest.mock import patch

import smtp_delivery


class SettingTest(unittest.TestCase):
    def test_mounted_secret_does_not_require_env_value(self):
        with tempfile.NamedTemporaryFile("w", delete=False) as handle:
            handle.write("test-only\n")
        try:
            with patch.dict(os.environ, {"SMTP_PASSWORD_FILE": handle.name}, clear=True):
                self.assertEqual(smtp_delivery.setting("SMTP_PASSWORD"), "test-only")
            # 同时提供明文与文件视为配置错误（必须放在同一个环境里）
            with patch.dict(os.environ, {"SMTP_PASSWORD_FILE": handle.name, "SMTP_PASSWORD": "plain"}, clear=True):
                with self.assertRaises(ValueError):
                    smtp_delivery.setting("SMTP_PASSWORD")
        finally:
            os.remove(handle.name)

    def test_missing_and_multiline_rejected(self):
        with patch.dict(os.environ, {}, clear=True):
            with self.assertRaises(ValueError):
                smtp_delivery.setting("SMTP_PASSWORD")
        with patch.dict(os.environ, {"SMTP_PASSWORD": "a\nb"}, clear=True):
            with self.assertRaises(ValueError):
                smtp_delivery.setting("SMTP_PASSWORD")


if __name__ == "__main__":
    unittest.main()
