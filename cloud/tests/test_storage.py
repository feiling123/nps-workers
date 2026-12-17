import sqlite3
import tempfile
import unittest
from pathlib import Path
from cloud.storage import MIGRATIONS, open_local, migrate, verify, copy_snapshot
from cloud.demo import events

DEVICE, ADMIN = "1"*32, "2"*32


class MigrationTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = Path(folder.name)
        self.db = self.open()
        migrate(self.db)
        self.db.execute("INSERT INTO administrators VALUES (?,0)", (ADMIN,))
        self.db.execute("INSERT INTO devices VALUES (?,?,?,?,?,?,?)",
                        (DEVICE,b"fixture","linux","amd64","demo","active",0))

    def open(self, path=":memory:"):
        conn = open_local(path)
        self.addCleanup(conn.close)
        return conn

    def test_replay(self):
        migrate(self.db)
        self.assertEqual(self.db.execute("SELECT count(*) FROM local_migrations").fetchone(),(len(list(MIGRATIONS.glob("[0-9][0-9][0-9][0-9]_*.sql"))),))
        self.assertEqual(self.db.execute("SELECT id FROM devices").fetchone(),(DEVICE,))

    def test_transactional_rollback(self):
        db = self.open()
        (self.dir/"0001_ok.sql").write_text("CREATE TABLE first_test(id INTEGER);")
        broken = self.dir/"0002_bad.sql"
        broken.write_text("CREATE TABLE second_test(id INTEGER); INVALID SQL;")
        with self.assertRaises(sqlite3.Error):
            migrate(db,self.dir)
        self.assertEqual(db.execute("SELECT name FROM sqlite_master").fetchall(), [])
        broken.write_text("CREATE TABLE second_test(id INTEGER);")
        migrate(db,self.dir)
        broken.write_text("SELECT 1;")
        with self.assertRaisesRegex(ValueError,"drift"):
            migrate(db,self.dir)

    def test_restore_does_not_overwrite(self):
        backup = self.dir/"backup.db"
        copy_snapshot(self.db,backup)
        self.db.execute("UPDATE devices SET state='disabled'")
        with self.assertRaises(FileExistsError):
            copy_snapshot(self.db,backup)
        restored = self.dir/"restored.db"
        copy_snapshot(self.open(backup), restored)
        db = self.open(restored)
        verify(db)
        migrate(db)
        self.assertEqual(db.execute("SELECT state FROM devices").fetchone(),("active",))
        self.assertEqual(self.db.execute("SELECT state FROM devices").fetchone(),("disabled",))

    def test_pending_changes_not_copied(self):
        self.db.execute("BEGIN")
        with self.assertRaises(ValueError):
            copy_snapshot(self.db,self.dir/"pending.db")
        self.assertFalse((self.dir/"pending.db").exists())

    def test_reference_and_terminal_state(self):
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute("INSERT INTO sync_summaries VALUES (?,0,1,'ok')",("3"*32,))
        self.db.execute("UPDATE devices SET state='revoked'")
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute("UPDATE devices SET state='active'")

    def test_history_guards(self):
        self.db.execute("INSERT INTO credential_records VALUES (?,?,?,0,8,2)",("3"*32, DEVICE, bytes(32)))
        self.db.execute("INSERT INTO registration_records VALUES (?,?,?,8,2,NULL)",("4"*32,DEVICE,bytes(32)))
        for sql in ("UPDATE credential_records SET revoked_ms=NULL",
                    "UPDATE registration_records SET used_ms=NULL"):
            with self.assertRaises(sqlite3.IntegrityError):
                self.db.execute(sql)

    def test_version_guards(self):
        self.db.execute("INSERT INTO policy_records VALUES (?,2,?,?,0)",(DEVICE,b"fixture",ADMIN))
        self.db.execute("INSERT INTO applied_receipts VALUES (?,1,0,?)",(DEVICE,b"fixture"))
        for sql in ("UPDATE policy_records SET version=1",
                    "UPDATE applied_receipts SET version=3",
                    "UPDATE applied_receipts SET version=1"):
            with self.assertRaises(sqlite3.IntegrityError):
                self.db.execute(sql)
        self.db.execute("UPDATE applied_receipts SET version=2")
        self.db.execute("INSERT INTO sync_summaries VALUES (?,0,1,'unavailable')",(DEVICE,))
        self.assertEqual(self.db.execute("SELECT version FROM applied_receipts").fetchone(),(2,))

    def test_demo(self):
        result=events(1_800_000_000_000)
        self.assertEqual(len(result),4)
        self.assertEqual(result[1]["Result"],"版本冲突")
        self.assertEqual(set(result[0]),{"Action","Time","Device","Result","Actor"})

    def test_write_failure_does_not_advance_persisted_version(self):
        self.db.execute("INSERT INTO policy_records VALUES (?,1,?,?,0)",(DEVICE,b"fixture",ADMIN))
        self.db.execute("PRAGMA query_only=ON")
        try:
            with self.assertRaisesRegex(sqlite3.OperationalError, "readonly"):
                self.db.execute("UPDATE policy_records SET version=2")
        finally:
            self.db.execute("PRAGMA query_only=OFF")
        self.assertEqual(self.db.execute("SELECT version FROM policy_records").fetchone(), (1,))

    def test_schema_upgrade_preserves_existing_audit(self):
        db=self.open()
        migration=Path(__file__).resolve().parents[1]/"migrations"/"0001_audit.sql"
        db.executescript(migration.read_text())
        db.execute("""INSERT INTO audit_events
            (occurred_at_ms,correlation_id,actor_id,action,result,reason_code)
            VALUES (0,?,?,'login','success','ok')""",("3"*32,ADMIN))
        migrate(db)
        self.assertEqual(db.execute("SELECT actor_id FROM audit_events").fetchall(),[(ADMIN,)])
