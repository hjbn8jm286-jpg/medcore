#!/usr/bin/env python3
"""Run fixture-only signature tests; no production network requests."""
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest

import update


def make_fixture(path, build, arch, bad=None):
    with tarfile.open(path, 'w:gz') as tar:
        def put(name, data, mode=0o644):
            x = tarfile.TarInfo(name)
            x.size, x.mode = len(data), mode
            tar.addfile(x, io.BytesIO(data))
        put('MedCore/MedCore', b'\x7fELF\x02\x01' + b'\x00' * 12 + {'arm64': b'\xb7\x00', 'x64': b'>\x00'}[arch], 0o755)
        put('MedCore/MedCore.dll', b'fixture')
        put('MedCore/release-build.json', json.dumps({'build': 1 if bad == 'identity' else build, 'arch': arch}).encode())
        if bad == 'traversal':
            put('MedCore/../private', b'bad')
        if bad in ('sym', 'hard', 'pipe'):
            x = tarfile.TarInfo('MedCore/bad')
            x.type = {'sym': tarfile.SYMTYPE, 'hard': tarfile.LNKTYPE, 'pipe': tarfile.FIFOTYPE}[bad]
            x.linkname = 'MedCore/MedCore'
            tar.addfile(x)


def sign(meta, key, directory):
    blob, sig = directory / 'blob', directory / 'sig'
    blob.write_bytes(json.dumps(meta).encode())
    subprocess.run(['openssl', 'pkeyutl', '-sign', '-rawin', '-inkey', str(key),
                    '-in', str(blob), '-out', str(sig)], check=True)
    return json.dumps({'manifest': base64.b64encode(blob.read_bytes()).decode(),
                       'signature': base64.b64encode(sig.read_bytes()).decode()}).encode()


class Updates(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.key = self.root / 'test-private'
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', str(self.key)], check=True)
        subprocess.run(['openssl', 'pkey', '-in', str(self.key), '-pubout', '-out',
                        str(self.root / 'release-public.pem')], check=True)
        (self.root / 'release-public.sha256').write_text(hashlib.sha256((self.root / 'release-public.pem').read_bytes()).hexdigest() + '\n')
        (self.root / 'versions/220').mkdir(parents=True)
        (self.root / 'current').symlink_to('versions/220')
        (self.root / 'user-study').write_text('preserve')

    def run_update(self, arch='arm64', build=221, bad=None):
        path = self.root / 'archive'
        make_fixture(path, build, ('x64' if arch == 'arm64' else 'arm64') if bad == 'elf' else arch, bad)
        art = path.read_bytes()
        meta = {'schema': 1, 'channel': 'linux-native', 'architectures': {
            arch: {'build': build, 'bytes': len(art), 'sha256': hashlib.sha256(art).hexdigest(),
                   'path': f'/downloads/MedCore-1.0.0-{build}-linux-{arch}.tar.gz'}}}
        envelope = sign(meta, self.key, self.root)
        if bad == 'signature':
            x = json.loads(envelope)
            x['signature'] = base64.b64encode(b'\x00' * 64).decode()
            envelope = json.dumps(x).encode()
        def open_fixture(name):
            return io.BytesIO(envelope if name == update.FEED else art[:-1] if bad == 'corrupt' else art)
        return update.check(self.root, arch, open_fixture, force=True)

    def test_arm64(self):
        self.assertIn('installed', self.run_update())
        self.assertEqual(update.current_build(self.root), 221)
        self.assertTrue((self.root / 'versions/220').exists())
        self.assertEqual((self.root / 'user-study').read_text(), 'preserve')
        self.assertEqual(self.run_update(build=220), 'no newer build')

    def test_x64(self):
        self.assertIn('installed', self.run_update(arch='x64'))
        self.assertEqual(update.current_build(self.root), 221)

    def test_bad(self):
        for mode in ('signature', 'corrupt', 'traversal', 'sym', 'hard', 'pipe', 'elf', 'identity'):
            with self.subTest(mode=mode):
                with self.assertRaises(ValueError):
                    self.run_update(bad=mode)
                self.assertEqual(os.readlink(self.root / 'current'), 'versions/220')
                self.assertFalse((self.root / 'versions/221').exists())

    def test_tampered_local_key_pin(self):
        (self.root / 'release-public.sha256').write_text('0' * 64)
        with self.assertRaisesRegex(ValueError, 'pinned fingerprint'):
            self.run_update()
        self.assertEqual(update.current_build(self.root), 220)

    def test_old_launch_after_network_failure(self):
        def offline(_):
            raise OSError('offline')
        with self.assertRaises(OSError):
            update.check(self.root, 'arm64', offline, force=True)
        self.assertEqual(update.current_build(self.root), 220)

    def test_recover_after_interruption_before_pointer_activation(self):
        from unittest.mock import patch
        with patch('update.atomic_link', side_effect=OSError('interrupted')):
            with self.assertRaises(OSError):
                self.run_update()
        self.assertEqual(update.current_build(self.root), 220)
        self.assertIn('installed', self.run_update())
        self.assertEqual(update.current_build(self.root), 221)


if __name__ == '__main__':
    unittest.main()
