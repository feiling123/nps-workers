"""Read-only inventory projection over synthetic in-memory data."""
import sqlite3
import unittest

from cloud.storage import migrate, open_local


class InventoryViewTests(unittest.TestCase):
    def setUp(self):
        self.db = open_local()
        self.addCleanup(self.db.close)
        migrate(self.db)

    def device(self, number, state="active"):
        identifier = f"{number:032x}"
        self.db.execute("""
            INSERT INTO devices
                (id, profile_ciphertext, platform, architecture, client_version, state)
            VALUES (?, ?, 'darwin', 'arm64', 'private-version', ?)
        """, (identifier, b"private-profile", state))
        return identifier

    def rows(self):
        return self.db.execute("SELECT * FROM inventory_status ORDER BY device_id").fetchall()

    def test_empty_and_unobserved(self):
        self.assertEqual(self.rows(), [])
        device = self.device(1)
        self.assertEqual(self.rows(), [(device, "darwin", "arm64", None, None, None, "active")])
        self.db.execute("INSERT INTO sync_summaries VALUES (?,NULL,50,'denied')", (device,))
        self.assertEqual(self.rows()[0][3:6], (None, 50, "denied"))

    def test_inactive_states_are_excluded_even_with_reports(self):
        for n, state in enumerate(("pending", "disabled", "revoked", "removed", "active")):
            device = self.device(n, state)
            self.db.execute("INSERT INTO sync_summaries VALUES (?,1,2,'ok')", (device,))
        self.assertEqual(self.rows(), [(device, "darwin", "arm64", 1, 2, "ok", "active")])
        self.db.execute("UPDATE devices SET state='disabled' WHERE id=?", (device,))
        self.assertEqual(self.rows(), [])

    def test_failed_observation_does_not_imply_new_success(self):
        first = self.device(1)
        second = self.device(2)
        self.db.execute("INSERT INTO sync_summaries VALUES (?,10,11,'ok')", (first,))
        self.db.execute("UPDATE sync_summaries SET observed_ms=20, outcome='unavailable'")
        self.db.execute("UPDATE devices SET platform='linux' WHERE id=?", (first,))
        migrate(self.db)
        self.assertEqual(self.rows(), [
            (first, "linux", "arm64", 10, 20, "unavailable", "active"),
            (second, "darwin", "arm64", None, None, None, "active"),
        ])

    def test_projection_is_bounded_and_read_only(self):
        device = self.device(1)
        self.db.execute("INSERT INTO credential_records VALUES (?,?,?,0,1,NULL)",
                        ("a" * 32, device, b"s" * 32))
        cursor = self.db.execute("SELECT * FROM inventory_status")
        self.assertEqual([field[0] for field in cursor.description], [
            "device_id", "platform", "architecture", "reported_ms", "observed_ms",
            "outcome", "state",
        ])
        self.assertEqual(cursor.fetchall(), [(device, "darwin", "arm64", None, None, None, "active")])
        with self.assertRaises(sqlite3.OperationalError):
            self.db.execute("UPDATE inventory_status SET platform='linux'")
