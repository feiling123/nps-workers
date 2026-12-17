"""Exercise the offline audit API against the real migration."""
import sqlite3
import unittest
from pathlib import Path

from cloud.audit import list_events, purge_expired


DAY = 86_400_000
NOW = DAY * 100
A = "a" * 32
B = "b" * 32


class AuditServiceTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        migration = Path(__file__).resolve().parents[1] / "migrations/0001_audit.sql"
        self.db.executescript(migration.read_text(encoding="utf-8"))
        self.db.executemany("""
            INSERT INTO audit_events
              (occurred_at_ms, actor_id, correlation_id, device_id, action, result, reason_code)
            VALUES (?, ?, ?, ?, ?, ?, ?)
        """, [
            (NOW - 30 * DAY - 1, A, B, A, "register", "success", "ok"),
            (NOW - 30 * DAY, A, B, A, "register", "failure", "already_used"),
            (NOW - DAY, A, B, B, "disable", "success", "ok"),
            (NOW, A, B, A, "disable", "success", "ok"),
            (NOW, A, B, A, "disable", "failure", "denied"),
        ])
        self.db.commit()

    def ids(self, **kwargs):
        return [event["event_id"] for event in list_events(self.db, **kwargs)]

    def test_metadata_ties_and_limit(self):
        events = list_events(self.db, limit=2)
        self.assertIs(type(events[0]), dict)
        self.assertEqual([event["event_id"] for event in events], [5, 4])
        self.assertEqual(events[0]["reason_code"], "denied")
        self.assertIsNone(self.db.row_factory)

    def test_filters(self):
        self.assertEqual(self.ids(device_id=B), [3])
        self.assertEqual(self.ids(action="register"), [2, 1])
        self.assertEqual(self.ids(result="failure"), [5, 2])
        self.assertEqual(self.ids(start_ms=NOW - DAY, end_ms=NOW), [3])
        self.assertEqual(self.ids(start_ms=NOW, end_ms=NOW), [])
        self.assertEqual(self.ids(device_id=A, action="disable", result="failure",
                                  start_ms=NOW, end_ms=NOW + 1), [5])

    def test_unknown_values_are_not_ignored(self):
        for field in ("device_id", "action", "result"):
            self.assertEqual(self.ids(**{field: "not an event's field"}), [])
            self.assertEqual(self.ids(**{field: ""}), [])

    def test_invalid_bounds(self):
        for params in (dict(limit=-1), dict(limit=1001), dict(limit=True),
                       dict(start_ms=-1), dict(start_ms=NOW, end_ms=NOW-1)):
            with self.subTest(params=params), self.assertRaises(ValueError):
                self.ids(**params)

    def test_sweep_boundary_and_transaction_control(self):
        self.assertEqual(purge_expired(self.db, now_ms=NOW), 1)
        self.assertEqual(self.ids(), [5, 4, 3, 2])
        self.assertEqual(purge_expired(self.db, now_ms=NOW), 0)
        self.assertEqual(purge_expired(self.db, now_ms=NOW, days=1), 1)
        self.assertEqual(self.ids(), [5, 4, 3])
        self.db.rollback()
        self.assertEqual(self.ids(), [5, 4, 3, 2, 1])

    def test_invalid_retention_does_not_delete(self):
        for params in (dict(days=0), dict(days=-1), dict(days=0.5),
                       dict(days=True), dict(days=30, now_ms=-1)):
            with self.subTest(params=params), self.assertRaises(ValueError):
                purge_expired(self.db, **{"now_ms": NOW, **params})
        self.assertEqual(len(self.ids()), 5)
