"""Local migration rehearsal. Never contacts Cloudflare."""
import hashlib
from pathlib import Path
import sqlite3

MIGRATIONS = Path(__file__).with_name("migrations")


def open_local(path=":memory:"):
    db = sqlite3.connect(path, isolation_level=None)
    db.execute("PRAGMA foreign_keys=ON")
    return db


def verify(db):
    if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
        raise ValueError("integrity check failed")
    if db.execute("PRAGMA foreign_key_check").fetchone():
        raise ValueError("foreign key check failed")


def migrate(db, folder=MIGRATIONS):
    """Track local rehearsal checksums separately from provider migrations."""
    if db.in_transaction:
        raise ValueError("finish pending changes first")
    if db.execute("PRAGMA foreign_keys").fetchone()[0] != 1:
        raise ValueError("foreign key checks required")
    files = sorted(folder.glob("[0-9][0-9][0-9][0-9]_*.sql"))
    if not files:
        raise ValueError("no migrations found")
    db.execute("BEGIN IMMEDIATE")
    try:
        db.execute("CREATE TABLE IF NOT EXISTS local_migrations "
                   "(name TEXT PRIMARY KEY, digest TEXT NOT NULL) STRICT")
        applied = dict(db.execute("SELECT name,digest FROM local_migrations ORDER BY name"))
        if list(applied) != [p.name for p in files[:len(applied)]]:
            raise ValueError("migration history is not a prefix")
        for path in files:
            raw = path.read_bytes()
            digest = hashlib.sha256(raw).hexdigest()
            if path.name in applied:
                if digest != applied[path.name]:
                    raise ValueError("migration drift: " + path.name)
                continue
            # executescript can implicitly commit. Keep DDL and history atomic.
            statement = ""
            for char in raw.decode():
                statement += char
                if char == ";" and sqlite3.complete_statement(statement):
                    db.execute(statement)
                    statement = ""
            if statement.strip():
                db.execute(statement)
            db.execute("INSERT INTO local_migrations VALUES (?,?)", (path.name, digest))
        verify(db)
        db.commit()
    except BaseException:
        db.rollback()
        raise


def copy_snapshot(db, destination):
    """Write a fresh backup or restore to an unused file; never overwrite."""
    if db.in_transaction:
        raise ValueError("finish pending changes first")
    verify(db)
    destination = Path(destination)
    destination.touch(mode=0o600, exist_ok=False)
    try:
        target = open_local(destination)
        try:
            db.backup(target)
            verify(target)
        finally:
            target.close()
    except BaseException:
        destination.unlink(missing_ok=True)
        raise
