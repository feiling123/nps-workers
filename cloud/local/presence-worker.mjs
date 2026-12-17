// Internal LAN presence registry. The outer local program terminates mutual
// TLS and derives device_id from the authorized client certificate; this
// worker only stores the server-verified metadata, never sends data to
// devices and offers exactly two routes: POST /observe and GET /list.
const PLATFORMS = ['darwin', 'linux', 'windows'];
const ARCHITECTURES = ['arm64', 'amd64'];
const MAX_DEVICES = 30;
const ONLINE_WINDOW_MS = 15000;

function reply(status, data) {
  return Response.json(data, {status});
}

// One atomic statement: a new device registers with samples=1 while fewer
// than 30 other devices exist; an existing one only advances while its
// platform and architecture are unchanged.
const UPSERT =
  "INSERT INTO presence(device_id,platform,architecture,last_seen_ms,samples) " +
  "SELECT ?,?,?,?,1 WHERE (SELECT COUNT(*) FROM presence WHERE device_id<>?) < " + MAX_DEVICES + " " +
  "ON CONFLICT(device_id) DO UPDATE SET last_seen_ms=excluded.last_seen_ms, samples=presence.samples+1 " +
  "WHERE presence.platform=excluded.platform AND presence.architecture=excluded.architecture";

async function observe(request, env) {
  let body;
  try { body = await request.json(); } catch { return reply(400, {error: 'bad_request'}); }
  if (typeof body !== 'object' || body === null || Array.isArray(body)) return reply(400, {error: 'bad_request'});
  const keys = Object.keys(body).sort();
  if (keys.length !== 3 || keys.join() !== 'architecture,device_id,platform') return reply(400, {error: 'bad_request'});
  const {device_id, platform, architecture} = body;
  if (typeof device_id !== 'string' || !/^[0-9a-f]{32}$/.test(device_id)) return reply(400, {error: 'bad_request'});
  if (typeof platform !== 'string' || !PLATFORMS.includes(platform)) return reply(400, {error: 'bad_request'});
  if (typeof architecture !== 'string' || !ARCHITECTURES.includes(architecture)) return reply(400, {error: 'bad_request'});
  const now = Date.now();
  try {
    await env.DB.prepare(UPSERT).bind(device_id, platform, architecture, now, device_id).run();
    // The read-back decides whether the conditional write applied.
    const row = await env.DB.prepare(
      "SELECT platform,architecture,last_seen_ms FROM presence WHERE device_id=?").bind(device_id).first();
    if (!row || row.platform !== platform || row.architecture !== architecture || row.last_seen_ms !== now) {
      return reply(409, {error: row ? 'device_conflict' : 'registry_full'});
    }
    return new Response(null, {status: 204});
  } catch {
    return reply(503, {error: 'data_unavailable'});
  }
}

async function list(env) {
  const now = Date.now();
  try {
    const {results} = await env.DB.prepare(
      "SELECT device_id,platform,architecture,last_seen_ms,samples FROM presence ORDER BY device_id").all();
    if (!Array.isArray(results)) return reply(503, {error: 'data_unavailable'});
    // The table is untrusted state: /list refuses anything observe could never
    // have written, namely more than MAX_DEVICES rows, duplicate ids or
    // non-positive timestamps.
    if (results.length > MAX_DEVICES) return reply(503, {error: 'data_unavailable'});
    const devices = [];
    const seen = new Set();
    for (const row of results) {
      if (typeof row !== 'object' || row === null || Array.isArray(row)) return reply(503, {error: 'data_unavailable'});
      const {device_id, platform, architecture, last_seen_ms, samples} = row;
      if (typeof device_id !== 'string' || !/^[0-9a-f]{32}$/.test(device_id)) return reply(503, {error: 'data_unavailable'});
      if (seen.has(device_id)) return reply(503, {error: 'data_unavailable'});
      seen.add(device_id);
      if (typeof platform !== 'string' || !PLATFORMS.includes(platform)) return reply(503, {error: 'data_unavailable'});
      if (typeof architecture !== 'string' || !ARCHITECTURES.includes(architecture)) return reply(503, {error: 'data_unavailable'});
      if (!Number.isSafeInteger(last_seen_ms) || last_seen_ms <= 0 || last_seen_ms > now) return reply(503, {error: 'data_unavailable'});
      if (!Number.isSafeInteger(samples) || samples < 1) return reply(503, {error: 'data_unavailable'});
      const age = now - last_seen_ms;
      devices.push({device_id, platform, architecture, last_seen_ms, samples, online: age >= 0 && age < ONLINE_WINDOW_MS});
    }
    return Response.json({now_ms: now, devices}, {status: 200});
  } catch {
    return reply(503, {error: 'data_unavailable'});
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.search) return reply(404, {error: 'not_found'});
    if (request.method === 'POST' && url.pathname === '/observe') return observe(request, env);
    if (request.method === 'GET' && url.pathname === '/list') return list(env);
    return reply(404, {error: 'not_found'});
  }
};
