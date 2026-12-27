"""Application-layer encryption for private sync payloads and library files.

Legacy plaintext remains readable. New writes are encrypted when a 32-byte key
is configured. Ciphertext is prefixed so mixed stores can be upgraded in place
without rewriting every existing record on deploy.
"""
from __future__ import annotations

import os
from pathlib import Path

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

MAGIC = b"MCENC1"
NONCE_LEN = 12


def _raw_key():
    file_name = os.environ.get("MEDCORE_DATA_KEY_FILE")
    env_key = os.environ.get("MEDCORE_DATA_KEY")
    if file_name and env_key:
        raise RuntimeError("ambiguous data key config")
    if file_name:
        value = Path(file_name).read_text().strip()
    elif env_key:
        value = env_key.strip()
    else:
        return None
    if len(value) == 64 and all(c in "0123456789abcdefABCDEF" for c in value):
        key = bytes.fromhex(value)
    else:
        key = value.encode()
    if len(key) != 32:
        raise RuntimeError("MEDCORE_DATA_KEY must be 32 raw bytes or 64 hex characters")
    return key


def encryption_enabled():
    return _raw_key() is not None


def is_encrypted(blob):
    try:
        return bytes(blob).startswith(MAGIC)
    except (TypeError, ValueError):
        return False


def encrypt(plain):
    if not isinstance(plain, (bytes, bytearray)):
        raise TypeError("plaintext must be bytes")
    key = _raw_key()
    if key is None:
        return bytes(plain)
    nonce = os.urandom(NONCE_LEN)
    return MAGIC + nonce + AESGCM(key).encrypt(nonce, bytes(plain), MAGIC)


def decrypt(blob):
    data = bytes(blob)
    if not data.startswith(MAGIC):
        return data
    key = _raw_key()
    if key is None:
        raise RuntimeError("encrypted data requires MEDCORE_DATA_KEY")
    nonce = data[len(MAGIC) : len(MAGIC) + NONCE_LEN]
    payload = data[len(MAGIC) + NONCE_LEN :]
    return AESGCM(key).decrypt(nonce, payload, MAGIC)


def encrypt_file(src, dest):
    dest.write_bytes(encrypt(Path(src).read_bytes()))
    os.chmod(dest, 0o600)


def decrypt_file_to(src, dest):
    Path(dest).write_bytes(decrypt(Path(src).read_bytes()))
    os.chmod(dest, 0o600)
