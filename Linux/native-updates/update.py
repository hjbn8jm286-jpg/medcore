#!/usr/bin/env python3
"""MedCore Linux user-level updater. The launcher and trust key are not updated remotely."""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import platform
import re
import shutil
import ssl
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request

ORIGIN = 'https://getmedcore.com'
FEED = '/downloads/linux-native-update.json'
MAX_ARCHIVE = 160 * 1024 * 1024
MAX_CONTENT = 450 * 1024 * 1024
ROOT = Path(__file__).resolve().parent
ARCH = {'aarch64': 'arm64', 'x86_64': 'x64'}.get(platform.machine())
BUILD_RE = re.compile(r'[1-9][0-9]{0,8}')
DIGEST_RE = re.compile(r'[0-9a-f]{64}')
PATH_RE = re.compile(r'/downloads/MedCore-[0-9]+\.[0-9]+\.[0-9]+-([1-9][0-9]*)-linux-(arm64|x64)\.tar\.gz')


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise ValueError('unexpected HTTP redirect')


def open_production(path):
    return urllib.request.build_opener(
        NoRedirect(), urllib.request.HTTPSHandler(context=ssl.create_default_context())
    ).open(ORIGIN + path, timeout=6)


def read_limited(source, maximum):
    with source:
        buf = source.read(maximum + 1)
    if len(buf) > maximum:
        raise ValueError('response too large')
    return buf


def verify_envelope(envelope, key, tmp):
    try:
        fields = json.loads(envelope)
        blob = base64.b64decode(fields['manifest'], validate=True)
        sig = base64.b64decode(fields['signature'], validate=True)
    except (KeyError, TypeError, ValueError) as exc:
        raise ValueError('invalid update envelope') from exc
    if len(blob) > 16384 or len(sig) != 64:
        raise ValueError('invalid signature size')
    (tmp / 'manifest').write_bytes(blob)
    (tmp / 'signature').write_bytes(sig)
    result = subprocess.run(
        ['openssl', 'pkeyutl', '-verify', '-pubin', '-inkey', str(key), '-rawin',
         '-in', str(tmp / 'manifest'), '-sigfile', str(tmp / 'signature')],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5,
    )
    if result.returncode != 0:
        raise ValueError('untrusted update signature')
    data = json.loads(blob)
    if data.get('schema') != 1 or data.get('channel') != 'linux-native':
        raise ValueError('unsupported update feed')
    return data


def current_build(root):
    name = os.readlink(root / 'current')
    if not re.fullmatch(r'versions/[1-9][0-9]{0,8}', name):
        raise ValueError('invalid local installation')
    return int(name.split('/')[1])


def download(source, out, size, digest):
    h = hashlib.sha256()
    count = 0
    with source, out.open('xb') as dest:
        while True:
            block = source.read(1024 * 1024)
            if not block:
                break
            count += len(block)
            if count > size:
                raise ValueError('archive exceeds signed size')
            h.update(block)
            dest.write(block)
    if count != size or h.hexdigest() != digest:
        raise ValueError('archive does not match signed size and SHA-256')


def verify_build(stage, build, arch):
    with (stage / 'release-build.json').open('rb') as handle:
        if json.loads(handle.read(1025)) != {'build': build, 'arch': arch}:
            raise ValueError('archive build identity mismatch')


def extract_package(archive, stage, arch):
    total, count = 0, 0
    seen = set()
    stage.mkdir(mode=0o700)
    with tarfile.open(archive, 'r|gz') as tar:
        for member in tar:
            parts = PurePosixPath(member.name).parts
            if (not parts or parts[0] != 'MedCore' or '..' in parts
                    or any(len(x) > 255 for x in parts) or len(parts) > 16
                    or not (member.isdir() or member.isfile()) or member.issparse()):
                raise ValueError('unexpected archive member')
            count += 1
            total += member.size
            if count > 2200 or total > MAX_CONTENT or parts in seen:
                raise ValueError('invalid archive structure or size')
            seen.add(parts)
            dst = stage.joinpath(*parts[1:])
            if member.isdir():
                dst.mkdir(mode=0o700, parents=True, exist_ok=True)
            else:
                dst.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                with tar.extractfile(member) as source, dst.open('xb') as out:
                    shutil.copyfileobj(source, out)
                    out.flush()
                    os.fsync(out.fileno())
                dst.chmod(0o700 if member.mode & 0o111 else 0o600)
    exe = stage / 'MedCore'
    with exe.open('rb') as handle:
        header = handle.read(20)
    machine = {'x64': 62, 'arm64': 183}[arch]
    if (header[:6] != b'\x7fELF\x02\x01' or len(header) != 20
            or int.from_bytes(header[18:20], 'little') != machine
            or not os.access(exe, os.X_OK) or not (stage / 'MedCore.dll').is_file()):
        raise ValueError('archive does not contain the expected native app')


def sync_dir(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def atomic_link(root, build, temp):
    staged_link = temp / 'current'
    staged_link.symlink_to(f'versions/{build}')
    os.replace(staged_link, root / 'current')
    sync_dir(root)


def check(root=ROOT, arch=ARCH, opener=open_production, *, force=False):
    if arch not in ('x64', 'arm64'):
        return 'unsupported architecture'
    with (root / 'update.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 'already checking'
        stamp = root / 'last-check'
        if not force and stamp.exists() and 0 <= time.time() - stamp.stat().st_mtime < 3600:
            return 'already checked recently'
        stamp.touch()
        with tempfile.TemporaryDirectory(dir=root, prefix='.update-') as directory:
            tmp = Path(directory)
            key = root / 'release-public.pem'
            with (root / 'release-public.sha256').open() as handle:
                expected = handle.read(66).strip()
            if not DIGEST_RE.fullmatch(expected) or hashlib.sha256(key.read_bytes()).hexdigest() != expected:
                raise ValueError('installed release key does not match its pinned fingerprint')
            data = verify_envelope(read_limited(opener(FEED), 32768), key, tmp)
            selected = data['architectures'][arch]
            build, size, digest, path = (selected[x] for x in ('build', 'bytes', 'sha256', 'path'))
            match = PATH_RE.fullmatch(path)
            if (type(build) != int or not BUILD_RE.fullmatch(str(build)) or type(size) != int
                    or not 0 < size <= MAX_ARCHIVE or not DIGEST_RE.fullmatch(digest)
                    or not match or match.group(1) != str(build) or match.group(2) != arch):
                raise ValueError('invalid signed package metadata')
            if build <= current_build(root):
                return 'no newer build'
            dest = root / 'versions' / str(build)
            archive = tmp / 'download.tar.gz'
            download(opener(path), archive, size, digest)
            extract_package(archive, tmp / 'package', arch)
            verify_build(tmp / 'package', build, arch)
            if dest.exists():
                # Recover if power was lost after staging but before activation.
                # Never trust the previously staged bytes; install the newly verified copy.
                dest.rename(tmp / 'previously-staged')
            for path, _, _ in os.walk(tmp / 'package', topdown=False):
                sync_dir(path)
            (tmp / 'package').rename(dest)
            sync_dir(dest.parent)
            atomic_link(root, build, tmp)
            return f'build {build} installed; active at next launch'


def main():
    try:
        print(check(force='--check-now' in sys.argv[1:]))
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError, tarfile.TarError) as exc:
        print(f'MedCore update not applied: {exc}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
