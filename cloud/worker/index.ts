// Read-only owner view. No device endpoints, access tokens or user input in logs.
import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from 'jose';

interface Bindings {
  ADMIN_HOST: string;
  ACCESS_ISSUER: string;
  ACCESS_AUD: string;
  OWNER_SUB: string;
  DB: { prepare(sql: string): { all(): Promise<{results: unknown[]}>; bind(value: string): { first(): Promise<unknown> } } };
}

const headers = {
  'cache-control': 'private, no-store',
  'x-content-type-options': 'nosniff',
  'referrer-policy': 'no-referrer',
  'content-security-policy': "default-src 'none'; frame-ancestors 'none'",
};
function reply(status: number, data: unknown) {
  return Response.json(data, { status, headers });
}

// Stored rows are untrusted: validate the published read-only contract before
// output, so malformed times, missing fields or extra columns never leak.
const PLATFORMS: readonly string[] = ['darwin', 'linux', 'windows'];
const ARCHITECTURES: readonly string[] = ['arm64', 'amd64'];
function validReport(row: unknown) {
  if (typeof row !== 'object' || row === null) return;
  const {device_id, platform, architecture, reported_ms, observed_ms} = row as Record<string, unknown>;
  if (typeof device_id !== 'string' || !/^[0-9a-f]{32}$/.test(device_id)) return;
  if (typeof platform !== 'string' || !PLATFORMS.includes(platform)) return;
  if (typeof architecture !== 'string' || !ARCHITECTURES.includes(architecture)) return;
  if (typeof reported_ms !== 'number' || typeof observed_ms !== 'number') return;
  if (!Number.isSafeInteger(reported_ms) || !Number.isSafeInteger(observed_ms)) return;
  if (reported_ms <= 0 || observed_ms < reported_ms || observed_ms > Date.now()) return;
  return {device_id, platform, architecture, reported_ms, observed_ms};
}

// Audit rows follow the 0001 migration contract: bounded enums, non-negative
// UTC milliseconds that cannot be in the future, and success only pairing
// with the neutral reason code.
const ACTIONS: readonly string[] = ['login','register','policy_change','rotate','disable','restore','revoke','delete'];
const RESULTS: readonly string[] = ['success','failure'];
const REASONS: readonly string[] = ['ok','denied','invalid','expired','already_used','conflict','unavailable','internal_error'];
function validAuditRow(row: unknown) {
  if (typeof row !== 'object' || row === null) return;
  const {occurred_at_ms, action, result, reason_code} = row as Record<string, unknown>;
  if (typeof occurred_at_ms !== 'number' || !Number.isSafeInteger(occurred_at_ms)) return;
  if (occurred_at_ms < 0 || occurred_at_ms > Date.now()) return;
  if (typeof action !== 'string' || !ACTIONS.includes(action)) return;
  if (typeof result !== 'string' || !RESULTS.includes(result)) return;
  if (typeof reason_code !== 'string' || !REASONS.includes(reason_code)) return;
  if ((result === 'success') !== (reason_code === 'ok')) return;
  return {occurred_at_ms, action, result, reason_code};
}

// Summary rows follow the 0002 device states aggregated by the fixed SQL:
// each state is reported at most once with a non-negative safe integer count.
const STATES: readonly string[] = ['pending','active','disabled','revoked','removed'];
function validSummaryRow(row: unknown) {
  if (typeof row !== 'object' || row === null) return;
  const {state, total} = row as Record<string, unknown>;
  if (typeof state !== 'string' || !STATES.includes(state)) return;
  if (typeof total !== 'number' || !Number.isSafeInteger(total) || total < 0) return;
  return {state, total};
}

let cached: {issuer: string, get: JWTVerifyGetKey} | undefined;
function keys(issuer: string): JWTVerifyGetKey {
  if (cached?.issuer !== issuer) {
    cached = {issuer, get: createRemoteJWKSet(new URL('/cdn-cgi/access/certs',issuer))};
  }
  return cached.get;
}

// Dependency injection is for local tests. The exported worker always uses the pinned issuer.
export function createHandler(resolve: (issuer:string)=>JWTVerifyGetKey) {
  return async (request: Request, env: Bindings) => {
    const {ACCESS_ISSUER: issuer, ACCESS_AUD: audience, OWNER_SUB: owner, ADMIN_HOST: host}=env;
    if (!host || !audience || !owner || !/^https:\/\/[a-z0-9-]+\.cloudflareaccess\.com$/.test(issuer)) {
      return reply(503,{error:'unconfigured'});
    }
    const url=new URL(request.url);
    if (url.origin!=='https://'+host) return reply(403,{error:'denied'});
    if (request.method!=='GET') return reply(405,{error:'read_only'});
    const report = /^\/v1\/inventory\/([0-9a-f]{32})$/.exec(url.pathname);
    if (url.search || (!report && !['/v1/me','/v1/audit','/v1/summary'].includes(url.pathname))) {
      return reply(404,{error:'not_found'});
    }
    const assertion=request.headers.get('Cf-Access-Jwt-Assertion');
    if (!assertion) return reply(401,{error:'authentication_required'});
    try {
      const {payload}=await jwtVerify(assertion,resolve(issuer),{
        algorithms:['RS256'],issuer,audience,requiredClaims:['sub','iat','exp'],
      });
      if(payload.sub!==owner || payload.type!=='app') return reply(403,{error:'denied'});
      if(url.pathname==='/v1/me') {
        return reply(200,{role:'owner',domain:host,expiresAt:payload.exp,readOnly:true});
      }
    } catch {
      return reply(401,{error:'identity_unverified'});
    }
    if (report?.[1]) {
      try {
        const row = await env.DB.prepare(
          "SELECT device_id, platform, architecture, reported_ms, observed_ms FROM inventory_status " +
          "WHERE device_id=? AND outcome='ok' AND reported_ms>0 AND observed_ms>=reported_ms "+
          "AND platform!='unknown' AND architecture!='unknown'"
        ).bind(report[1]).first();
        const valid = validReport(row);
        if (!valid || valid.device_id !== report[1]) return reply(404,{error:'no_current_report'});
        return reply(200,valid);
      } catch {
        return reply(503,{error:'data_unavailable'});
      }
    }
    const audit=url.pathname==='/v1/audit';
    const sql=audit
      ? 'SELECT occurred_at_ms, action, result, reason_code FROM audit_events ORDER BY occurred_at_ms DESC,event_id DESC LIMIT 50'
      : 'SELECT state,COUNT(*) AS total FROM devices GROUP BY state ORDER BY state';
    try {
      const {results}=await env.DB.prepare(sql).all();
      if (!Array.isArray(results)) throw new Error();
      // Project every row to the published columns first; one malformed,
      // row or duplicated state makes the whole view unavailable
      // instead of returning partial data.
      const rows: unknown[] = [];
      const states = new Set<string>();
      for (const row of results) {
        if (audit) {
          const valid = validAuditRow(row);
          if (!valid) throw new Error();
          rows.push(valid);
        } else {
          const valid = validSummaryRow(row);
          if (!valid || states.has(valid.state)) throw new Error();
          states.add(valid.state);
          rows.push(valid);
        }
      }
      return reply(200,{results:rows});
    } catch {
      return reply(503,{error:'data_unavailable'});
    }
  };
}
export default {fetch:createHandler(keys)};
