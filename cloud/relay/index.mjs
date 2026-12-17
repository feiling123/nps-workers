// relay-v1 entry worker: routes registration and the two per-device WebSocket
// sides into the RelayRoom durable object keyed by device_id. Any other plain
// request serves the landing page: PAGE_HTML verbatim when configured, else a
// reverse proxy to PAGE_TARGET, else a short built-in explanation page.
// /register and /relay keep their original strict behavior, including 404.
import {RelayRoom} from './room.mjs';
import {admin, managedRoom} from './device-index.mjs';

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

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (/^\/admin(\/|$)/.test(url.pathname)) return admin(request, env);
    const register = request.method === 'POST' && /^\/register\/([0-9a-f]{32})$/.exec(url.pathname);
    if (register && env.ADMIN_KEY) return new Response(null, {status:403});
    if (register) return env.RELAY.get(env.RELAY.idFromName(register[1])).fetch(request);
    const relay = request.method === 'GET' && /^\/relay\/([0-9a-f]{32})\/(npc|mac)$/.exec(url.pathname);
    if (relay) {
      if (request.headers.get('Upgrade') !== 'websocket') return new Response('not found', {status: 404});
      if (env.ADMIN_KEY) return managedRoom(env, relay[1]).fetch(request);
      return env.RELAY.get(env.RELAY.idFromName(relay[1])).fetch(request);
    }
    if (/^\/(register|relay|admin|internal)(\/|$)/i.test(url.pathname)) return new Response('not found', {status: 404});
    return page(request, env);
  }
};
