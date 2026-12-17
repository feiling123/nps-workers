-- Management metadata only. No plaintext profiles, private keys or free-form logs.
CREATE TABLE IF NOT EXISTS administrators (
    id TEXT PRIMARY KEY CHECK(length(CAST(id AS BLOB))=32 AND length(id)=32 AND id NOT GLOB '*[^0-9a-f]*'),
    created_ms INTEGER NOT NULL CHECK(created_ms>=0)
) STRICT;
CREATE TABLE IF NOT EXISTS agent_sessions (
    id TEXT PRIMARY KEY CHECK(length(CAST(id AS BLOB))=32 AND length(id)=32 AND id NOT GLOB '*[^0-9a-f]*'),
    admin_id TEXT NOT NULL REFERENCES administrators(id),
    expires_ms INTEGER NOT NULL CHECK(expires_ms>0),
    revoked_ms INTEGER CHECK(revoked_ms>=0)
) STRICT;
CREATE INDEX IF NOT EXISTS session_owner ON agent_sessions(admin_id,expires_ms);

CREATE TABLE IF NOT EXISTS devices (
    id TEXT PRIMARY KEY CHECK(length(CAST(id AS BLOB))=32 AND length(id)=32 AND id NOT GLOB '*[^0-9a-f]*'),
    profile_ciphertext BLOB NOT NULL CHECK(length(profile_ciphertext)>0),
    platform TEXT NOT NULL CHECK(platform IN ('windows','linux','darwin','unknown')),
    architecture TEXT NOT NULL CHECK(architecture IN ('amd64','arm64','unknown')),
    client_version TEXT CHECK(length(client_version) BETWEEN 1 AND 64),
    state TEXT NOT NULL CHECK(state IN ('pending','active','disabled','revoked','removed')),
    registered_ms INTEGER CHECK(registered_ms>=0)
) STRICT;
CREATE INDEX IF NOT EXISTS devices_by_state ON devices(state, registered_ms);
CREATE TRIGGER IF NOT EXISTS final_device_state BEFORE UPDATE OF state ON devices
WHEN (OLD.state='removed' AND NEW.state!='removed') OR
     (OLD.state='revoked' AND NEW.state NOT IN ('revoked','removed'))
BEGIN SELECT RAISE(ABORT,'terminal device state'); END;

CREATE TABLE IF NOT EXISTS credential_records (
    id TEXT PRIMARY KEY CHECK(length(CAST(id AS BLOB))=32 AND length(id)=32 AND id NOT GLOB '*[^0-9a-f]*'),
    device_id TEXT NOT NULL REFERENCES devices(id),
    fingerprint BLOB NOT NULL UNIQUE CHECK(length(fingerprint)=32),
    issued_ms INTEGER NOT NULL CHECK(issued_ms>=0),
    expires_ms INTEGER NOT NULL CHECK(expires_ms>issued_ms),
    revoked_ms INTEGER CHECK(revoked_ms>=issued_ms)
) STRICT;
CREATE INDEX IF NOT EXISTS credential_owner ON credential_records(device_id,expires_ms);
CREATE TRIGGER IF NOT EXISTS final_revocation BEFORE UPDATE ON credential_records
WHEN OLD.revoked_ms IS NOT NULL
BEGIN SELECT RAISE(ABORT,'revoked record is immutable'); END;

CREATE TABLE IF NOT EXISTS registration_records (
    id TEXT PRIMARY KEY CHECK(length(CAST(id AS BLOB))=32 AND length(id)=32 AND id NOT GLOB '*[^0-9a-f]*'),
    device_id TEXT NOT NULL REFERENCES devices(id),
    digest BLOB NOT NULL UNIQUE CHECK(length(digest)=32),
    expires_ms INTEGER NOT NULL CHECK(expires_ms>0),
    used_ms INTEGER CHECK(used_ms>=0 AND used_ms<expires_ms),
    cancelled_ms INTEGER CHECK(cancelled_ms>=0),
    CHECK(used_ms IS NULL OR cancelled_ms IS NULL)
) STRICT;
CREATE INDEX IF NOT EXISTS registration_owner ON registration_records(device_id);
CREATE TRIGGER IF NOT EXISTS final_registration BEFORE UPDATE ON registration_records
WHEN OLD.used_ms IS NOT NULL OR OLD.cancelled_ms IS NOT NULL
BEGIN SELECT RAISE(ABORT,'closed registration'); END;

CREATE TABLE IF NOT EXISTS policy_records (
    device_id TEXT PRIMARY KEY REFERENCES devices(id),
    version INTEGER NOT NULL CHECK(version>0),
    signed_ciphertext BLOB NOT NULL CHECK(length(signed_ciphertext)>0),
    modified_by TEXT NOT NULL REFERENCES administrators(id),
    modified_ms INTEGER NOT NULL CHECK(modified_ms>=0)
) STRICT;
CREATE TRIGGER IF NOT EXISTS increasing_policy BEFORE UPDATE ON policy_records
WHEN NEW.version<=OLD.version OR NEW.device_id<>OLD.device_id
BEGIN SELECT RAISE(ABORT,'policy version conflict'); END;

CREATE TABLE IF NOT EXISTS applied_receipts (
    device_id TEXT PRIMARY KEY REFERENCES policy_records(device_id),
    version INTEGER NOT NULL CHECK(version>0),
    applied_ms INTEGER NOT NULL CHECK(applied_ms>=0),
    details_ciphertext BLOB NOT NULL CHECK(length(details_ciphertext)>0)
) STRICT;
CREATE TRIGGER IF NOT EXISTS receipt_initial BEFORE INSERT ON applied_receipts
WHEN NEW.version>(SELECT version FROM policy_records WHERE device_id=NEW.device_id)
BEGIN SELECT RAISE(ABORT,'unknown version'); END;
CREATE TRIGGER IF NOT EXISTS receipt_progress BEFORE UPDATE ON applied_receipts
WHEN NEW.device_id<>OLD.device_id OR NEW.version<=OLD.version OR
     NEW.version>(SELECT version FROM policy_records WHERE device_id=NEW.device_id)
BEGIN SELECT RAISE(ABORT,'invalid receipt version'); END;

CREATE TABLE IF NOT EXISTS sync_summaries (
    device_id TEXT PRIMARY KEY REFERENCES devices(id),
    last_success_ms INTEGER CHECK(last_success_ms>=0),
    observed_ms INTEGER NOT NULL CHECK(observed_ms>=0 AND observed_ms>=last_success_ms),
    outcome TEXT NOT NULL CHECK(outcome IN ('ok','unknown','unavailable','invalid','denied'))
) STRICT;

CREATE TABLE IF NOT EXISTS usage_windows (
    window_start_ms INTEGER NOT NULL CHECK(window_start_ms>=0),
    metric TEXT NOT NULL CHECK(length(metric) BETWEEN 1 AND 48),
    source TEXT NOT NULL CHECK(source IN ('local','provider')),
    unit TEXT NOT NULL CHECK(unit IN ('requests','messages','ms','rows','bytes','GB-s','GB-month','operations')),
    value REAL NOT NULL CHECK(value>=0),
    updated_ms INTEGER NOT NULL CHECK(updated_ms>=window_start_ms),
    PRIMARY KEY(window_start_ms,metric,source)
) STRICT;
