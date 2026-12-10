#!/usr/bin/env python3
"""Install the stable native Linux launcher from a trusted local release kit."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import re
import subprocess
import tempfile

from update import ARCH, BUILD_RE, DIGEST_RE, MAX_ARCHIVE, ROOT, extract_package, sync_dir, verify_build


def sha256(path):
    h = hashlib.sha256()
    with path.open('rb') as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def menu_entry(prefix):
    # Quote desktop Exec explicitly, with desktop-string and Exec escaping.
    path = str(prefix / 'launch')
    if not re.fullmatch(r'/[A-Za-z0-9_./ -]+', path):
        raise ValueError('install location is not supported by the launcher generator')
    icon = str(prefix / 'current/Assets/medcore.ico')
    data = Path(os.environ.get('XDG_DATA_HOME') or (Path.home() / '.local/share'))
    apps = data / 'applications'
    apps.mkdir(parents=True, exist_ok=True)
    target = apps / 'org.medcore.NativeUpdater.desktop'
    with target.open('x') as handle:
        handle.write(f'[Desktop Entry]\nType=Application\nName=MedCore\nExec="{path}"\n'
                     f'Icon={icon}\nTerminal=false\nCategories=Education;\n')
    return target


def install(archive, build, digest, key, fingerprint, prefix):
    if ARCH not in ('x64', 'arm64') or not BUILD_RE.fullmatch(build):
        raise ValueError('unsupported architecture or build')
    if shutil.which('openssl') is None:
        raise ValueError('OpenSSL 3 is required for signed updates')
    if (archive.stat().st_size > MAX_ARCHIVE or not DIGEST_RE.fullmatch(digest)
            or not DIGEST_RE.fullmatch(fingerprint) or sha256(archive) != digest
            or sha256(key) != fingerprint):
        raise ValueError('install kit checksum or public-key fingerprint mismatch')
    public = subprocess.check_output(
        ['openssl', 'pkey', '-pubin', '-in', str(key), '-outform', 'DER'], timeout=5
    )
    if len(public) != 44 or public[:12] != bytes.fromhex('302a300506032b6570032100'):
        raise ValueError('release key must be Ed25519')
    prefix.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(dir=prefix.parent, prefix='.medcore-install-'))
    try:
        (stage / 'versions').mkdir()
        extract_package(archive, stage / 'versions' / build, ARCH)
        verify_build(stage / 'versions' / build, int(build), ARCH)
        (stage / 'current').symlink_to(f'versions/{build}')
        for name in ('update.py', 'launch'):
            shutil.copy2(ROOT / name, stage / name)
        shutil.copyfile(key, stage / 'release-public.pem')
        (stage / 'release-public.sha256').write_text(fingerprint + '\n')
        # No existing app or data may be replaced by initial setup.
        if prefix.exists() or prefix.is_symlink():
            raise FileExistsError(f'{prefix} already exists')
        stage.rename(prefix)
        sync_dir(prefix.parent)
        print(prefix / 'launch')
    finally:
        if stage.exists():
            shutil.rmtree(stage)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--archive', type=Path, required=True)
    p.add_argument('--build', required=True)
    p.add_argument('--sha256', required=True)
    p.add_argument('--key', type=Path, required=True)
    p.add_argument('--key-fingerprint', required=True)
    p.add_argument('--prefix', type=Path, default=Path.home() / '.local/opt/medcore-native')
    p.add_argument("--no-menu", action="store_true", help="do not add an application-menu launcher")
    a = p.parse_args()
    prefix = a.prefix.resolve()
    install(a.archive, a.build, a.sha256, a.key, a.key_fingerprint, prefix)
    if not a.no_menu:
        try:
            print(menu_entry(prefix))
        except (OSError, ValueError) as exc:
            print(f"Application installed; menu unchanged ({exc}). Use {prefix}/launch.")


if __name__ == '__main__':
    main()
