// Audit window for GET /admin/audit: validates stored events strictly against
// the board shape (extra fields, bad values or future timestamps throw, even
// on expired rows), then returns a new array with the last 30 days (boundary
// inclusive), input order preserved and at most the first 50 rows. Only the
// five fixed fields are accepted, so device names, keys or request bodies
// can never appear.
const ACTIONS = ['create', 'rename', 'rotate', 'delete'];
const RESULTS = ['success', 'stale', 'disabled'];
const KEYS = 'action,actor,at_ms,record_id,result';
const WINDOW_MS = 30 * 24 * 60 * 60 * 1000;

export function auditWindow(events, now) {
  if (!Array.isArray(events)) throw new Error('invalid events');
  if (!Number.isSafeInteger(now) || now <= 0) throw new Error('invalid now');
  let previous = now;
  for (const event of events) {
    if (typeof event !== 'object' || event === null || Array.isArray(event)) throw new Error('invalid event');
    if (Object.keys(event).sort().join() !== KEYS) throw new Error('invalid fields');
    const {at_ms, actor, action, record_id, result} = event;
    if (!Number.isSafeInteger(at_ms) || at_ms <= 0 || at_ms > previous) throw new Error('invalid at_ms');
    previous = at_ms;
    if (actor !== 'owner' || !ACTIONS.includes(action) || !RESULTS.includes(result)) throw new Error('invalid values');
    if (typeof record_id !== 'string' || !/^[0-9a-f]{32}$/.test(record_id)) throw new Error('invalid record_id');
  }
  return events.filter((event) => event.at_ms >= now - WINDOW_MS).slice(0, 50);
}
