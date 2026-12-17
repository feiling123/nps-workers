"""Independent local recovery drill over the real SQLite migrations.

Exercises only the existing production interfaces in cloud.storage:
fictional devices and summaries in an isolated database, a backup, a
deliberately failing migration with full transaction rollback, disaster
recovery from the backup, restored data and view verification, and a
corrupted backup that must never replace healthy data. No cloud commands.
Uncovered: provider-side D1 backups, concurrent writers and WAL recovery.
"""
import shutil
import sqlite3
import tempfile
import unittest
from pathlib import Path

from cloud.storage import MIGRATIONS, copy_snapshot, migrate, open_local, verify

VIEW = ("SELECT device_id,platform,architecture,reported_ms,observed_ms,outcome,state "
        "FROM inventory_status ORDER BY device_id")
FICTIONAL = (
    ("a"*32, "linux", "amd64", "active", 1000, 1100),
    ("b"*32, "darwin", "arm64", "active", 2000, 2100),
    ("c"*32, "windows", "amd64", "disabled", 3000, 3100),
)
EXPECTED_VIEW = sorted((row[0], row[1], row[2], row[4], row[5], "ok", "active")
                       for row in FICTIONAL if row[3] == "active")


class RecoveryDrill(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = Path(folder.name)

    def open(self, path):
        db = open_local(path)
        self.addCleanup(db.close)
        return db

    def seed(self, db):
        for device_id, platform, architecture, state, reported, observed in FICTIONAL:
            db.execute("INSERT INTO devices(id,profile_ciphertext,platform,architecture,state,registered_ms)"
                       " VALUES (?,?,?,?,?,?)",
                       (device_id, b"fixture", platform, architecture, state, observed))
            db.execute("INSERT INTO sync_summaries VALUES (?,?,?,?)",
                       (device_id, reported, observed, "ok"))

    def test_recovery_drill(self):
        live = self.dir/"live.db"
        db = self.open(live)
        migrate(db)
        self.seed(db)
        verify(db)
        self.assertEqual(db.execute(VIEW).fetchall(), EXPECTED_VIEW)

        # Backup the healthy database before any risky change.
        backup = self.dir/"backup.db"
        copy_snapshot(db, backup)

        # A deliberately failing migration rolls back without a trace.
        folder = self.dir/"migrations"
        shutil.copytree(MIGRATIONS, folder)
        (folder/"0004_broken.sql").write_text("CREATE TABLE drill_scratch(id INTEGER); INVALID SQL;")
        with self.assertRaises(sqlite3.Error):
            migrate(db, folder)
        self.assertFalse(db.in_transaction)
        self.assertEqual(db.execute("SELECT count(*) FROM local_migrations").fetchone(),
                         (len(list(MIGRATIONS.glob("[0-9][0-9][0-9][0-9]_*.sql"))),))
        self.assertIsNone(db.execute("SELECT name FROM sqlite_master WHERE name='drill_scratch'").fetchone())
        verify(db)
        self.assertEqual(db.execute("SELECT count(*) FROM devices").fetchall(), [(len(FICTIONAL),)])

        # Disaster: the live file is destroyed after the backup was taken.
        db.close()
        live.write_bytes(b"disaster: this is not a database")
        with self.assertRaises(sqlite3.DatabaseError):
            verify(self.open(live))

        # Recovery restores the backup into a fresh file and re-checks it.
        restored = self.dir/"restored.db"
        copy_snapshot(self.open(backup), restored)
        recovered = self.open(restored)
        migrate(recovered)
        verify(recovered)
        self.assertEqual(recovered.execute(VIEW).fetchall(), EXPECTED_VIEW)
        self.assertEqual(recovered.execute("SELECT id,state FROM devices ORDER BY id").fetchall(),
                         sorted((row[0], row[3]) for row in FICTIONAL))
        self.assertEqual(recovered.execute("SELECT device_id,last_success_ms,observed_ms,outcome"
                                           " FROM sync_summaries ORDER BY device_id").fetchall(),
                         sorted((row[0], row[4], row[5], "ok") for row in FICTIONAL))

        # A corrupted backup never replaces the healthy recovered data.
        corrupt = self.dir/"corrupt.db"
        corrupt.write_bytes(backup.read_bytes()[: backup.stat().st_size // 2])
        damaged = self.open(corrupt)
        with self.assertRaises((sqlite3.DatabaseError, ValueError)):
            copy_snapshot(damaged, self.dir/"attempt.db")
        self.assertFalse((self.dir/"attempt.db").exists())
        with self.assertRaises((sqlite3.DatabaseError, ValueError)):
            copy_snapshot(damaged, restored)
        with self.assertRaises(FileExistsError):
            copy_snapshot(self.open(backup), restored)
        verify(recovered)
        self.assertEqual(recovered.execute(VIEW).fetchall(), EXPECTED_VIEW)


if __name__ == "__main__":
    unittest.main()
