"""Offline audit operations. Callers own the SQLite transaction."""
import sqlite3


_MAX_INT = (1 << 63) - 1
_DAY_MS = 86_400_000


def _integer(name, value, minimum=0, maximum=_MAX_INT):
    if type(value) is not int or not minimum <= value <= maximum:
        raise ValueError(f"{name} must be an integer between {minimum} and {maximum}")


def list_events(db: sqlite3.Connection, *, limit=100, start_ms=None, end_ms=None,
                device_id=None, action=None, result=None):
    """Return up to 1,000 metadata dictionaries, newest first, in [start_ms, end_ms)."""
    _integer("limit", limit, 1, 1000)
    for name, value in (("start_ms", start_ms), ("end_ms", end_ms)):
        if value is not None:
            _integer(name, value)
    if start_ms is not None and end_ms is not None and start_ms > end_ms:
        raise ValueError("start_ms must not exceed end_ms")

    clauses = []
    values = []
    for condition, value in (
        ("occurred_at_ms >= ?", start_ms),
        ("occurred_at_ms < ?", end_ms),
        ("device_id = ?", device_id),
        ("action = ?", action),
        ("result = ?", result),
    ):
        if value is not None:
            clauses.append(condition)
            values.append(value)
    sql = """
        SELECT event_id, occurred_at_ms, correlation_id, actor_id, device_id,
               action, result, reason_code, version_before, version_after
        FROM audit_events
    """
    if clauses:
        sql += " WHERE " + " AND ".join(clauses)
    sql += " ORDER BY occurred_at_ms DESC, event_id DESC LIMIT ?"
    cursor = db.cursor()
    cursor.row_factory = sqlite3.Row
    return [dict(row) for row in cursor.execute(sql, (*values, limit))]


def purge_expired(db: sqlite3.Connection, *, now_ms, days=30):
    """Delete events strictly older than the retention window. Return the row count."""
    _integer("now_ms", now_ms)
    _integer("days", days, 1, _MAX_INT // _DAY_MS)
    cutoff = now_ms - days * _DAY_MS
    return db.execute("DELETE FROM audit_events WHERE occurred_at_ms < ?", (cutoff,)).rowcount
