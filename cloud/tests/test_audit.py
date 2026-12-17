"""Run with python3 -B -m unittest discover -s cloud/tests."""
import sqlite3
import unittest
from pathlib import Path


MIGRATION = (Path(__file__).resolve().parents[1] / "migrations" /
             "0001_audit.sql").read_text(encoding="utf-8")
NOW = 1_800_000_000_000
DEVICE = "a" * 32


class AuditTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.executescript(MIGRATION)

    def record(self, **overrides):
        row = dict(occurred_at_ms=NOW, actor_id="1" * 32, device_id=DEVICE,
                   correlation_id="2" * 32, action="register", result="success",
                   reason_code="ok", version_before=None, version_after=None)
        row.update(overrides)
        self.db.execute("""
            INSERT INTO audit_events (
                occurred_at_ms, actor_id, device_id, correlation_id, action,
                result, reason_code, version_before, version_after
            ) VALUES (
                :occurred_at_ms, :actor_id, :device_id, :correlation_id, :action,
                :result, :reason_code, :version_before, :version_after
            )
        """, row)

    def test_reapply_keeps_history(self):
        self.record(action="login", device_id=None)
        for action in ("register", "rotate", "disable", "restore", "revoke", "delete"):
            self.record(action=action)
        self.record(action="policy_change", version_before=0, version_after=1)
        self.db.executescript(MIGRATION)
        self.assertEqual(self.db.execute("SELECT count(*) FROM audit_events").fetchone(), (8,))

    def test_failures_without_known_actor_or_device(self):
        self.record(action="login", result="failure", reason_code="denied",
                    actor_id=None, device_id=None)
        self.record(result="failure", reason_code="already_used", actor_id=None)

    def test_metadata_only(self):
        fields = {row[1] for row in self.db.execute("PRAGMA table_info(audit_events)")}
        self.assertEqual(fields, {"event_id", "occurred_at_ms", "actor_id", "device_id",
                                  "correlation_id", "action", "result", "reason_code",
                                  "version_before", "version_after"})
        for field in ("actor_id", "device_id", "correlation_id", "action", "result",
                      "reason_code", "occurred_at_ms", "version_before", "version_after"):
            with self.subTest(field=field), self.assertRaises(sqlite3.IntegrityError):
                self.record(**{field: "private free-form message"})

    def test_invalid_combinations(self):
        for row in (
            dict(actor_id=None), dict(device_id=None), dict(occurred_at_ms=-1),
            dict(actor_id="a" * 32 + "\x00extra"), dict(result="failure"),
            dict(reason_code="denied"), dict(action="policy_change"),
            dict(action="policy_change", version_before=2, version_after=1),
            dict(version_after=1),
        ):
            with self.subTest(row=row), self.assertRaises(sqlite3.IntegrityError):
                self.record(**row)

    def test_device_time_filter_and_tie_order(self):
        self.record(occurred_at_ms=NOW - 1)
        self.record(device_id="b" * 32)
        self.record(action="disable")
        self.record(action="restore")
        self.record(occurred_at_ms=NOW + 1)
        rows = self.db.execute("""
            SELECT action FROM audit_events WHERE device_id = ?
                AND occurred_at_ms >= ? AND occurred_at_ms < ?
            ORDER BY occurred_at_ms DESC, event_id DESC
        """, (DEVICE, NOW, NOW + 1))
        self.assertEqual(rows.fetchall(), [("restore",), ("disable",)])

    def test_retention_boundary_and_repeat(self):
        cutoff = NOW - 30 * 86_400_000
        for offset in (-1, 0, 1):
            self.record(occurred_at_ms=cutoff + offset)
        for expected in (1, 0):
            sweep = self.db.execute("DELETE FROM audit_events WHERE occurred_at_ms < ?",
                                    (cutoff,))
            self.assertEqual(sweep.rowcount, expected)
        rows = self.db.execute("SELECT occurred_at_ms FROM audit_events ORDER BY 1")
        self.assertEqual(rows.fetchall(), [(cutoff,), (cutoff + 1,)])


if __name__ == "__main__":
    unittest.main()
