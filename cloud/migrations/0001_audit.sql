-- All IDs are opaque 128-bit identifiers encoded as lowercase hexadecimal.
-- Never use a token as an identifier. Keep historical IDs after device removal.
CREATE TABLE IF NOT EXISTS audit_events (
    event_id INTEGER PRIMARY KEY,
    occurred_at_ms INTEGER NOT NULL CHECK (occurred_at_ms >= 0),
    correlation_id TEXT NOT NULL CHECK (
        length(CAST(correlation_id AS BLOB)) = 32 AND length(correlation_id) = 32
        AND correlation_id NOT GLOB '*[^0-9a-f]*'
    ),
    actor_id TEXT CHECK (
        length(CAST(actor_id AS BLOB)) = 32 AND length(actor_id) = 32
        AND actor_id NOT GLOB '*[^0-9a-f]*'
    ),
    device_id TEXT CHECK (
        length(CAST(device_id AS BLOB)) = 32 AND length(device_id) = 32
        AND device_id NOT GLOB '*[^0-9a-f]*'
    ),
    action TEXT NOT NULL CHECK (action IN (
        'login', 'register', 'policy_change', 'rotate', 'disable',
        'restore', 'revoke', 'delete'
    )),
    result TEXT NOT NULL CHECK (result IN ('success', 'failure')),
    reason_code TEXT NOT NULL CHECK (reason_code IN (
        'ok', 'denied', 'invalid', 'expired', 'already_used',
        'conflict', 'unavailable', 'internal_error'
    )),
    version_before INTEGER CHECK (version_before >= 0),
    version_after INTEGER CHECK (version_after >= 0),
    CHECK ((result = 'success') = (reason_code = 'ok')),
    CHECK (actor_id IS NOT NULL OR result = 'failure'),
    CHECK (action = 'login' OR device_id IS NOT NULL OR result = 'failure'),
    CHECK (
        (action = 'policy_change' AND result = 'success'
            AND version_before IS NOT NULL AND version_after IS NOT NULL
            AND version_after > version_before)
        OR ((action <> 'policy_change' OR result = 'failure')
            AND version_before IS NULL AND version_after IS NULL)
    )
) STRICT;

CREATE INDEX IF NOT EXISTS audit_by_time
    ON audit_events (occurred_at_ms, event_id);

CREATE INDEX IF NOT EXISTS audit_by_device_time
    ON audit_events (device_id, occurred_at_ms, event_id);

-- Default retention is 30 elapsed UTC days. The caller supplies the cutoff
-- as Unix milliseconds. Equal timestamps remain until the next sweep.
-- DELETE FROM audit_events WHERE occurred_at_ms < ?;
