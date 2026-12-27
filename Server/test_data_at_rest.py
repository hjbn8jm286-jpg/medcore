import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import data_at_rest


class DataAtRestTest(unittest.TestCase):
    def test_plaintext_passthrough_without_key(self):
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("MEDCORE_DATA_KEY", None)
            os.environ.pop("MEDCORE_DATA_KEY_FILE", None)
            self.assertEqual(data_at_rest.encrypt(b"legacy"), b"legacy")
            self.assertEqual(data_at_rest.decrypt(b"legacy"), b"legacy")

    def test_roundtrip_and_legacy_read(self):
        key = "11" * 32
        with patch.dict(os.environ, {"MEDCORE_DATA_KEY": key}, clear=False):
            sealed = data_at_rest.encrypt(b"private-study")
            self.assertTrue(sealed.startswith(data_at_rest.MAGIC))
            self.assertNotEqual(sealed, b"private-study")
            self.assertEqual(data_at_rest.decrypt(sealed), b"private-study")
            self.assertEqual(data_at_rest.decrypt(b"legacy-plain"), b"legacy-plain")

    def test_file_helpers(self):
        key = "22" * 32
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, {"MEDCORE_DATA_KEY": key}):
            src = Path(folder) / "plain"
            enc = Path(folder) / "enc"
            out = Path(folder) / "out"
            src.write_bytes(b"abc" * 100)
            data_at_rest.encrypt_file(src, enc)
            self.assertTrue(enc.read_bytes().startswith(data_at_rest.MAGIC))
            data_at_rest.decrypt_file_to(enc, out)
            self.assertEqual(out.read_bytes(), src.read_bytes())
