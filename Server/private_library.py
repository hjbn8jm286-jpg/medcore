"""Private documents and non-secret reader preferences, on an explicitly configured data volume."""
import fcntl
import hashlib
import os
import re
import shutil
import sqlite3
import tempfile
import time
import uuid
from contextlib import closing, contextmanager
from pathlib import Path

from flask import abort, after_this_request, jsonify, request, send_file

from data_at_rest import MAGIC, decrypt, encrypt, encryption_enabled


def volume():
    value = os.environ.get("MEDCORE_PRIVATE_VOLUME")
    if not value:
        abort(503)
    path = Path(value)
    if not path.is_absolute() or not path.is_dir():
        abort(503)
    if path.stat().st_dev == Path("/").stat().st_dev and os.environ.get("MEDCORE_LIBRARY_TEST_VOLUME") != "1":
        abort(503)
    return path


def folder(user):
    return volume() / hashlib.sha256(user.encode()).hexdigest()


@contextmanager
def catalog(user):
    root = folder(user)
    root.mkdir(mode=0o700, exist_ok=True)
    with closing(sqlite3.connect(root/"library.sqlite", timeout=20)) as db:
        db.row_factory = sqlite3.Row
        db.execute("""CREATE TABLE IF NOT EXISTS entries(id TEXT PRIMARY KEY, name TEXT NOT NULL,
            kind TEXT NOT NULL, digest TEXT, size INTEGER NOT NULL, value INTEGER NOT NULL,
            version INTEGER NOT NULL, operation TEXT NOT NULL)""")
        db.execute("BEGIN IMMEDIATE")
        yield db, root
        db.commit()


@contextmanager
def account_lock(user):
    root = folder(user)
    with (root.parent / (root.name + ".lock")).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield root


@contextmanager
def retire_library(user):
    if not os.environ.get("MEDCORE_PRIVATE_VOLUME"):
        yield
        return
    with account_lock(user) as root:
        retired = root.with_suffix(".retired")
        if root.exists():
            root.rename(retired)
        try:
            yield
        except BaseException:
            if retired.exists():
                retired.rename(root)
            raise
        if retired.exists():
            shutil.rmtree(retired)


def file_encrypted(path):
    with Path(path).open("rb") as handle:
        return handle.read(len(MAGIC)) == MAGIC


def plain_size(path):
    path = Path(path)
    if not file_encrypted(path):
        return path.stat().st_size
    return len(decrypt(path.read_bytes()))


def decrypt_to_temp(stored):
    fd, name = tempfile.mkstemp(prefix="medcore-lib-", suffix=".plain")
    try:
        os.write(fd, decrypt(stored))
    finally:
        os.close(fd)
    os.chmod(name, 0o600)
    return name


def valid_uuid(value):
    try:
        return isinstance(value, str) and str(uuid.UUID(value)) == value.lower()
    except ValueError:
        return False


def register(app, current_account, transaction, limit=None):
    prefix = "/v1/private-library"
    max_file = 256 * 1024 * 1024
    quota = 2 * 1024 * 1024 * 1024

    def enforce_limit(scope, maximum, seconds):
        if limit is not None:
            limit(scope, maximum, seconds)

    def recover_retired(root):
        retired = root.with_suffix(".retired")
        if retired.exists() and not root.exists():
            retired.rename(root)

    def used_bytes(root):
        if not root.is_dir():
            return 0
        return sum(p.stat().st_size for p in root.iterdir() if re.fullmatch("[a-f0-9]{64}", p.name))

    @app.before_request
    def library_limit():
        if request.path.startswith(prefix+"/files/"):
            request.max_content_length = max_file

    @app.get(prefix)
    def library_list():
        user = current_account()["id"]
        enforce_limit("library-list:" + user, 120, 60)
        with account_lock(user) as root:
            current_account()
            recover_retired(root)
            with catalog(user) as (db,_):
                rows = db.execute("SELECT id,name,kind,digest,size,value,version FROM entries ORDER BY id")
                return jsonify(entries=[dict(r) for r in rows])

    @app.put(prefix+"/files/<checksum>")
    def upload(checksum):
        user = current_account()["id"]
        if not re.fullmatch("[0-9a-f]{64}",checksum):
            abort(400)
        enforce_limit("library-upload:" + user, 30, 600)
        size = request.content_length
        if size is None or not 0 < size <= max_file:
            abort(413)
        with account_lock(user) as root:
            current_account()
            recover_retired(root)
            root.mkdir(mode=0o700, exist_ok=True)
            if (root / checksum).is_file():
                return "",204
            if used_bytes(root) + size > quota or shutil.disk_usage(root).free < size + 64*1024*1024:
                abort(app.response_class(status=507))
        # Stream and hash outside account_lock and SQLite transactions so slow uploads
        # never stall concurrent metadata operations or account-level locks.
        temp = root.parent / f".upload-{root.name}-{uuid.uuid4().hex}.partial"
        hasher = hashlib.sha256()
        try:
            count = 0
            fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "wb") as out:
                while chunk := request.stream.read(256*1024):
                    count += len(chunk)
                    if count > max_file:
                        abort(413)
                    hasher.update(chunk)
                    out.write(chunk)
                out.flush()
                os.fsync(out.fileno())
            if count != size or hasher.hexdigest() != checksum:
                abort(422)
            with account_lock(user) as locked_root:
                current_account()
                recover_retired(locked_root)
                locked_root.mkdir(mode=0o700, exist_ok=True)
                path = locked_root / checksum
                if path.is_file():
                    return "",204
                if used_bytes(locked_root) + size > quota or shutil.disk_usage(locked_root).free < 64*1024*1024:
                    abort(app.response_class(status=507))
                if encryption_enabled():
                    sealed = locked_root / f".seal-{uuid.uuid4().hex}"
                    try:
                        sealed.write_bytes(encrypt(temp.read_bytes()))
                        os.chmod(sealed, 0o600)
                        sealed.replace(path)
                    finally:
                        sealed.unlink(missing_ok=True)
                else:
                    temp.replace(path)
        finally:
            temp.unlink(missing_ok=True)
        return "",204

    @app.get(prefix+"/files/<checksum>")
    def download(checksum):
        user = current_account()["id"]
        if not re.fullmatch("[0-9a-f]{64}",checksum):
            abort(400)
        enforce_limit("library-download:" + user, 240, 60)
        with account_lock(user) as root:
            current_account()
            recover_retired(root)
            path = root / checksum
            if not path.is_file():
                abort(404)
            encrypted = file_encrypted(path)
        serve = path
        cleanup = None
        if encrypted:
            cleanup = decrypt_to_temp(path.read_bytes())
            serve = Path(cleanup)
        allowed = {path.resolve()}
        if cleanup:
            allowed.add(Path(cleanup).resolve())
        if Path(serve).resolve() not in allowed:
            abort(404)
        response = send_file(serve, mimetype="application/octet-stream", conditional=True, etag=checksum)
        response.cache_control.no_store = True
        if cleanup:
            @after_this_request
            def _cleanup(resp):
                Path(cleanup).unlink(missing_ok=True)
                return resp
        return response

    @app.put(prefix+"/entries/<key>")
    def update(key):
        user = current_account()["id"]
        enforce_limit("library-entry:" + user, 120, 60)
        body = request.get_json(silent=True)
        if not isinstance(body,dict):
            abort(400)
        kind, name, checksum = (body.get(k) for k in ("kind","name","digest"))
        value, version, operation = (body.get(k) for k in ("value","version","operation"))
        if type(version) != int or not 0 <= version < 2**62 or type(value) != int or not isinstance(name,str) or not 1 <= len(name) <= 255:
            abort(400)
        if not valid_uuid(operation):
            abort(400)
        if kind == "preference":
            allowed = {"reader-font": range(10, 43), "reader-appearance": range(3), "library-sort": range(2)}
            if key not in allowed or checksum is not None or value not in allowed[key]:
                abort(400)
        elif kind in ("pdf","image"):
            if not valid_uuid(key) or not isinstance(checksum,str) or not re.fullmatch("[0-9a-f]{64}",checksum) or not 1 <= value <= 100000:
                abort(400)
        else:
            abort(400)
        with account_lock(user) as locked_root:
            current_account()
            recover_retired(locked_root)
            with catalog(user) as (db,root):
                old = db.execute("SELECT * FROM entries WHERE id=?",(key,)).fetchone()
                if old and old["operation"] == operation:
                    if (old["kind"],old["name"],old["digest"],old["value"]) != (kind,name,checksum,value):
                        abort(409)
                    return jsonify(version=old["version"])
                if (old["version"] if old else 0) != version:
                    abort(409)
                if checksum and not (root/checksum).is_file():
                    abort(422)
                if not old and db.execute("SELECT count(*) FROM entries").fetchone()[0] >= 10000:
                    abort(413)
                size = plain_size(root/checksum) if checksum else 0
                db.execute("INSERT OR REPLACE INTO entries VALUES(?,?,?,?,?,?,?,?)",
                           (key,name,kind,checksum,size,value,version+1,operation))
                return jsonify(version=version+1)
