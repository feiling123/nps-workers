// relay-v1 entry worker: routes registration and the two per-device WebSocket
// sides into the RelayRoom durable object keyed by device_id. Any other plain
// request serves the landing page: PAGE_HTML verbatim when configured, else a
// reverse proxy to PAGE_TARGET, else a short built-in explanation page.
// ADMIN_PATH and RELAY_PATH move the management and relay families to custom
// prefixes (empty = default /admin and /relay; malformed or colliding values
// fail that family closed with 503). Custom prefixes are rewritten to the
// canonical /admin and /relay paths before forwarding, so /register, /internal
// and every downstream handler keep their original strict behavior. Custom
// paths only obfuscate; authentication stays with ADMIN_KEY and the handshake.
import {RelayRoom} from './room.mjs';
import {admin, managedRoom} from './device-index.mjs';
import {withIngressNetwork} from './npc-network.mjs';

export {RelayRoom};
export {DeviceIndex} from './device-index.mjs';

const PAGE_MEDIA_TYPE = 'text/html; charset=utf-8';
const DEFAULT_PAGE = '<!DOCTYPE html>\n'
  + '<html lang="zh-CN"><head><meta charset="utf-8"><title>nps relay</title></head>\n'
  + '<body><h1>nps 中继端点</h1>\n'
  + '<p>此服务仅提供 nps 中继数据面，不包含管理界面，也不向设备下发任何数据。</p>\n'
  + '<ul>\n'
  + '<li>设备侧与管理侧 WebSocket：<code>/relay/&lt;device_id&gt;/npc</code> 与 <code>/relay/&lt;device_id&gt;/mac</code></li>\n'
  + '<li>设备注册（仅存指纹哈希）：<code>POST /register/&lt;device_id&gt;</code></li>\n'
  + '</ul></body></html>';

const DEFAULT_ADMIN = '/admin';
const DEFAULT_RELAY = '/relay';
const PATH_SHAPE = /^\/[A-Za-z0-9_-]{1,32}(\/[A-Za-z0-9_-]{1,32}){0,3}$/;
const FIXED_PATHS = ['/register', '/internal'];

function text(value) {
  return typeof value === 'string' ? value : '';
}

function html(body) {
  return new Response(body, {headers: {'content-type': PAGE_MEDIA_TYPE}});
}

async function proxy(request, target) {
  const url = new URL(request.url);
  let upstream;
  try {
    upstream = new URL(target.replace(/\/+$/, '') + url.pathname + url.search);
  } catch {
    return new Response('bad target', {status: 502});
  }
  const headers = new Headers(request.headers);
  // A configured landing site must not receive credentials intended for this Worker.
  for (const name of ['host', 'authorization', 'proxy-authorization', 'cookie', 'cf-access-jwt-assertion']) {
    headers.delete(name);
  }
  // Redirects are passed through to the caller, never followed here.
  return fetch(upstream, {method: request.method, headers, body: request.body, redirect: 'manual'});
}

function page(request, env) {
  const configured = text(env.PAGE_HTML);
  if (configured) return html(configured);
  const target = text(env.PAGE_TARGET);
  if (target) return proxy(request, target);
  return html(DEFAULT_PAGE);
}

// A pathname belongs to a family prefix only at a segment boundary, so
// /adminpathx never matches /adminpath.
const under = (pathname, base) => pathname === base || pathname.startsWith(base + '/');

// The websocket route shape <base>/<device_id>/(npc|mac), matched without a
// regular expression so raw, possibly malformed configured values stay safe.
function relayShape(pathname, base) {
  if (!base || !pathname.startsWith(base + '/')) return null;
  const rest = pathname.slice(base.length + 1).split('/');
  if (rest.length !== 2 || !/^[0-9a-f]{32}$/.test(rest[0]) || (rest[1] !== 'npc' && rest[1] !== 'mac')) return null;
  return [rest[0], rest[1]];
}

// Prefix configuration is validated once per isolate and cached.
let ROUTES;
function routes(env) {
  const adminRaw = text(env.ADMIN_PATH);
  const relayRaw = text(env.RELAY_PATH);
  if (ROUTES && ROUTES.adminRaw === adminRaw && ROUTES.relayRaw === relayRaw) return ROUTES;
  const shaped = (value) => PATH_SHAPE.test(value) && value.length <= 64;
  const reserved = (value) => FIXED_PATHS.some((name) => value === name || value.startsWith(name + '/'));
  const adminPath = adminRaw || DEFAULT_ADMIN;
  const relayPath = relayRaw || DEFAULT_RELAY;
  const clash = (a, b) => under(a, b) || under(b, a);
  const adminBad = !!adminRaw && (!shaped(adminRaw) || reserved(adminRaw) || clash(adminRaw, relayPath));
  const relayBad = !!relayRaw && (!shaped(relayRaw) || reserved(relayRaw) || clash(relayRaw, adminPath));
  // A bad value still names the prefix it wanted; illegal trailing slashes are
  // stripped so fail-closed matching can find the intended routes.
  const trim = (value) => value.replace(/\/+$/, '');
  ROUTES = {adminRaw, relayRaw, adminPath, relayPath, adminBad, relayBad,
    badAdminBase: adminBad ? trim(adminRaw) : '', badRelayBase: relayBad ? trim(relayRaw) : ''};
  return ROUTES;
}

// Rebuild a request on the canonical family path so the downstream handlers
// and durable objects keep seeing /admin and /relay. Passing the original
// request as init preserves method, headers, body (duplex) and, critically,
// the websocket upgrade pairing that a manually rebuilt Request would lose.
function reroute(request, from, to) {
  const url = new URL(request.url);
  url.pathname = to + url.pathname.slice(from.length);
  return new Request(url, request);
}

const unavailable = () => Response.json({error: 'unavailable'}, {status: 503, headers: {'cache-control': 'no-store'}});

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const routing = routes(env);
    // The register family is fixed and never moves.
    const register = request.method === 'POST' && /^\/register\/([0-9a-f]{32})$/.exec(url.pathname);
    if (register && env.ADMIN_KEY) return new Response(null, {status: 403});
    if (register) return env.RELAY.get(env.RELAY.idFromName(register[1])).fetch(request);
    // Relay family: exact websocket routes under the effective prefix, or the
    // whole family closed under both prefixes when the value is invalid.
    if (!routing.relayBad) {
      const relay = request.method === 'GET' && relayShape(url.pathname, routing.relayPath);
      if (relay) {
        if (request.headers.get('Upgrade') !== 'websocket') return new Response('not found', {status: 404});
        const room = env.ADMIN_KEY ? managedRoom(env, relay[0]) : env.RELAY.get(env.RELAY.idFromName(relay[0]));
        const forwarded = routing.relayPath === DEFAULT_RELAY ? request : reroute(request, routing.relayPath, DEFAULT_RELAY);
        return room.fetch(env.ADMIN_KEY && relay[1] === 'npc' ? withIngressNetwork(forwarded, request) : forwarded);
      }
    } else if (request.method === 'GET' &&
        (relayShape(url.pathname, DEFAULT_RELAY) || relayShape(url.pathname, routing.badRelayBase))) {
      return unavailable();
    }
    // Admin family under the effective prefix, or closed under both prefixes.
    if (routing.adminBad) {
      if (under(url.pathname, DEFAULT_ADMIN) || (routing.badAdminBase && under(url.pathname, routing.badAdminBase))) {
        return unavailable();
      }
    } else if (under(url.pathname, routing.adminPath)) {
      return admin(routing.adminPath === DEFAULT_ADMIN ? request : reroute(request, routing.adminPath, DEFAULT_ADMIN), env);
    }
    // Remaining paths under the relay prefix keep the strict 404 of /relay/*.
    const relayGuard = routing.relayBad ? routing.badRelayBase : routing.relayPath;
    if (relayGuard && under(url.pathname, relayGuard)) return new Response('not found', {status: 404});
    if (/^\/(register|relay|admin|internal)(\/|$)/i.test(url.pathname)) return new Response('not found', {status: 404});
    return page(request, env);
  }
};
