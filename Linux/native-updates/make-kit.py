#!/usr/bin/env python3
"""Prepare a versioned artifact and user-level install kit from a native publish directory."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import tarfile
import tempfile

from update import MAX_ARCHIVE, ROOT, extract_package

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--publish', type=Path, required=True, help='approved self-contained Avalonia publish directory')
p.add_argument('--build', type=int, required=True)
p.add_argument('--version', required=True)
p.add_argument('--arch', choices=('arm64', 'x64'), required=True)
p.add_argument('--key', type=Path, required=True, help='offline release PUBLIC key PEM')
p.add_argument('--output', type=Path, required=True)
a = p.parse_args()
if not 1 <= a.build <= 999999999 or not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', a.version):
    p.error('invalid build or version')
a.output.mkdir(parents=True, exist_ok=True)
name = f'MedCore-{a.version}-{a.build}-linux-{a.arch}'
with tempfile.TemporaryDirectory(dir=a.output) as directory:
    temp = Path(directory)
    stage = temp / 'MedCore'
    if any(x.is_symlink() or not (x.is_dir() or x.is_file()) for x in a.publish.rglob('*')):
        p.error('publish directory contains a non-regular item')
    shutil.copytree(a.publish, stage)
    (stage / 'release-build.json').write_text(json.dumps({'build': a.build, 'arch': a.arch}) + '\n')
    package = temp / (name + '.tar.gz')
    with tarfile.open(package, 'w:gz') as tar:
        tar.add(stage, arcname='MedCore')
    if package.stat().st_size > MAX_ARCHIVE:
        p.error('package exceeds maximum')
    extract_package(package, temp / 'validated', a.arch)
    kit = temp / 'kit'
    kit.mkdir()
    for file in ('update.py', 'bootstrap.py', 'launch'):
        shutil.copy2(ROOT / file, kit / file)
    shutil.copy2(a.key, kit / 'release-public.pem')
    kit_artifact = kit / package.name
    shutil.copy2(package, kit_artifact)
    def sha(path):
        with path.open('rb') as h:
            digest = hashlib.sha256()
            for chunk in iter(lambda: h.read(1024 * 1024), b''):
                digest.update(chunk)
            return digest.hexdigest()
    digest, pin = sha(package), sha(a.key)
    install = kit / 'install'
    install.write_text(f'''#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")"
exec python3 bootstrap.py --archive {package.name} --build {a.build} --sha256 {digest} --key release-public.pem --key-fingerprint {pin}
''')
    install.chmod(0o755)
    installer = temp / (name + '-install-kit.tar.gz')
    with tarfile.open(installer, 'w:gz') as tar:
        tar.add(kit, arcname='MedCore-Install')
    for src in (package, installer):
        with (a.output / src.name).open('xb') as out, src.open('rb') as source:
            shutil.copyfileobj(source, out)
    print(json.dumps({'build': a.build, 'bytes': package.stat().st_size, 'sha256': digest,
                      'path': '/downloads/' + package.name, 'public_key_sha256': pin,
                      'install_kit_sha256': sha(installer)}))
