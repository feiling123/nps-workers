-- Authorization state does not imply live connectivity. Preserve NULL for
-- missing observations, and retain the last success after a later failure.
CREATE VIEW IF NOT EXISTS inventory_status AS
SELECT d.id AS device_id,
       d.platform,
       d.architecture,
       s.last_success_ms AS reported_ms,
       s.observed_ms,
       s.outcome,
       d.state
FROM devices AS d
LEFT JOIN sync_summaries AS s ON s.device_id = d.id
WHERE d.state = 'active';
