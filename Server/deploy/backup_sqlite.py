"""Create an exclusive, permission-restricted SQLite backup and rehearse restoration."""
import argparse
import fcntl
import secrets
import os
from pathlib import Path
import sqlite3
import tempfile
from contextlib import closing


def backup(source, destination):
    source = Path(source).resolve(strict=True)
    destination = Path(destination)
    fd = os.open(destination, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    os.close(fd)
    try:
        with closing(sqlite3.connect(source.as_uri() + "?mode=ro", uri=True)) as live, closing(sqlite3.connect(destination)) as snapshot:
            live.backup(snapshot)
            with tempfile.TemporaryDirectory(dir=destination.parent) as scratch, closing(sqlite3.connect(Path(scratch) / "restored.sqlite")) as restored:
                snapshot.backup(restored)
                if restored.execute("PRAGMA integrity_check").fetchall() != [("ok",)] or restored.execute("PRAGMA foreign_key_check").fetchone():
                    raise ValueError("restored database failed integrity checks")
                from itertools import zip_longest
                if any(a != b for a, b in zip_longest(snapshot.iterdump(), restored.iterdump())):
                    raise ValueError("restored data differs from backup")
    except BaseException:
        destination.unlink()
        raise


def prepare_renewal_schema(connection, source):
    """Serialize first startup across workers; preserve and verify any legacy database first."""
    if connection.execute("SELECT 1 FROM sqlite_master WHERE name='session_renewals'").fetchone():
        return
    source = Path(source)
    with open(str(source) + ".migration.lock", "a") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        if connection.execute("SELECT 1 FROM sqlite_master WHERE name='session_renewals'").fetchone():
            return
        if connection.execute("SELECT 1 FROM sqlite_master WHERE type='table' LIMIT 1").fetchone():
            directory = Path(os.environ.get("MEDCORE_BACKUP_DIR", source.parent / "migration-backups"))
            directory.mkdir(mode=0o700, parents=True, exist_ok=True)
            backup(source, directory / ("before-session-renewal-" + secrets.token_hex(8) + ".sqlite"))
        connection.execute("""CREATE TABLE session_renewals(
            session_hash TEXT PRIMARY KEY REFERENCES sessions(hashed) ON DELETE CASCADE,
            proof_hash TEXT NOT NULL, authenticated_at INTEGER NOT NULL)""")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source")
    parser.add_argument("destination")
    args = parser.parse_args()
    backup(args.source, args.destination)
    print("Backup restored successfully; integrity, foreign keys and logical contents verified.")
