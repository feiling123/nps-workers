// One owner per deployment. Only the index stores managed authentication material.
import {DurableObject} from 'cloudflare:workers';
import {deviceName} from './admin-input.mjs';
import {auditWindow} from './audit.mjs';
import {networkHeader} from './npc-network.mjs';

const maxDevices = 30;
const headers = {'cache-control':'no-store'};
const reply = (body, status = 200) => Response.json(body, {status, headers});
const fail = (status, error) => reply({error}, status);
const hex = bytes => Array.from(bytes, n => n.toString(16).padStart(2, '0')).join('');
const random = size => crypto.getRandomValues(new Uint8Array(size));

export function indexFor(env) {
  return env.INDEX.get(env.INDEX.idFromName('owner'));
}

export function managedRoom(env, id) {
  return env.RELAY.get(env.RELAY.idFromName('managed:' + id));
}

export async function admin(request, env) {
  // No public first-time setup. The owner provisions the secret outside this API.
  if (!env.ADMIN_KEY) return fail(404, 'unavailable');
  if (!/^[!-~]{32,128}$/.test(env.ADMIN_KEY) || !env.INDEX) return fail(503, 'unavailable');
  // Shape first, auth second: scanners probing shapes under a custom prefix
  // must not learn from a 401 that they found the management family.
  const {pathname, search} = new URL(request.url);
  const history = pathname === '/admin/audit' && request.method === 'GET';
  if (search || (!history && !/^\/admin\/devices(?:\/[0-9a-f]{32}(?:\/rotate)?)?$/.test(pathname))) {
    return fail(404, 'not_found');
  }
  const auth = request.headers.get('authorization') || '';
  const expected = 'Bearer ' + env.ADMIN_KEY;
  const bytes = new TextEncoder();
  if (auth.length !== expected.length || !/^[ -~]+$/.test(auth) ||
      !crypto.subtle.timingSafeEqual(bytes.encode(auth), bytes.encode(expected))) {
    return fail(401, 'unauthorized');
  }
  // Forward only a whitelisted method/path and JSON, never the bearer or other headers.
  const opts = {method:request.method};
  // Older clients reject every unknown field. Only expand an authenticated list on request.
  if (pathname === '/admin/devices' && request.method === 'GET' && request.headers.get(networkHeader) === '1') {
    opts.headers = {[networkHeader]:'1'};
  }
  const match = request.headers.get('if-match');
  if (match !== null) {
    if (!/^"[1-9][0-9]{0,15}"$/.test(match)) return fail(400, 'invalid_revision');
    opts.headers = {...opts.headers, 'if-match':match};
  }
  try {
    if (request.body) {
      const bytes = new Uint8Array(2048);
      let length = 0;
      const reader = request.body.getReader();
      for (;;) {
        const {done, value} = await reader.read();
        if (done) break;
        if (length + value.length > bytes.length) {
          await reader.cancel();
          return fail(400, 'invalid_body');
        }
        bytes.set(value, length);
        length += value.length;
      }
      if (length) {
        if (pathname.endsWith('/rotate') || request.method === 'DELETE') return fail(400, 'invalid_body');
        opts.body = bytes.slice(0, length);
      }
    }
    return await indexFor(env).fetch('https://index.invalid' + pathname, opts);
  } catch { return fail(503, 'unavailable'); }
}

export class DeviceIndex extends DurableObject {
  constructor(state, env) {
    super(state, env);
    this.store = state.storage;
    this.bindings = env;
    this.tail = Promise.resolve();
  }

  async fetch(request) {
    const path = new URL(request.url).pathname;
    const lookup = /^\/internal\/credential\/([0-9a-f]{32})$/.exec(path);
    if (lookup && request.method === 'GET') {
      const row = await this.store.get('device:' + lookup[1]);
      return row && !row.revoked ? reply({fingerprint:row.fingerprint}) : fail(404, 'not_found');
    }
    // Serialize competing rotations/deletions, including the room close acknowledgement.
    const op = this.enqueue(() => this.handle(request, path));
    return op.catch(() => fail(503, 'unavailable'));
  }

  enqueue(operation) {
    const op = this.tail.then(operation);
    this.tail = op.catch(() => {});
    return op;
  }

  // Keep successful edits and their audit entries in the same transaction.
  // The temporary disabled entry survives a crash while closing a room.
  async commit(action, record_id, result, apply, finish = false) {
    await this.store.transaction(async txn => {
      const now = Date.now();
      const prior = auditWindow((await txn.get('history')) ?? [], now);
      if (finish && prior[0]?.result === 'disabled' && prior[0].action === action &&
          prior[0].record_id === record_id) prior.shift();
      const events = auditWindow([{at_ms:now, actor:'owner', action, record_id, result}, ...prior], now);
      if (apply) await apply(txn);
      await this.saveHistory(txn, events);
    });
  }

  async saveHistory(txn, events) {
    if (!events.length) {
      await txn.delete('history');
      await txn.deleteAlarm();
      return;
    }
    await txn.put('history', events);
    await txn.setAlarm(events.at(-1).at_ms + 30 * 86400000 + 1);
  }

  alarm() {
    return this.enqueue(() => this.store.transaction(async txn => {
      const events = auditWindow((await txn.get('history')) ?? [], Date.now());
      await this.saveHistory(txn, events);
    }));
  }

  async handle(request, path) {
    const method = request.method;
    if (path === '/admin/audit' && method === 'GET') {
      const now_ms = Date.now();
      return reply({now_ms, events:auditWindow((await this.store.get('history')) ?? [], now_ms)});
    }
    if (path === '/admin/devices' && method === 'GET') {
      const includeNetwork = request.headers.get(networkHeader) === '1';
      const rows = await this.store.list({prefix:'device:'});
      const devices = await Promise.all(Array.from(rows.values(), async row => {
        const {record_id, device_id, name, created_ms, revoked, revision = 1} = row;
        const opts = includeNetwork && !revoked ? {headers:{[networkHeader]:'1'}} : {};
        const status = await managedRoom(this.bindings, device_id).fetch('https://room.invalid/internal/status', opts);
        if (!status.ok) throw Error('status unavailable');
        const {sides, last_seen_ms, npc_network} = await status.json();
        const live = revoked ? {npc:false, mac:false} : sides;
        const device = {record_id, device_id, name, created_ms, revision, revoked, online:live.npc, last_seen_ms, sides:live};
        if (includeNetwork && !revoked && npc_network) device.npc_network = npc_network;
        return device;
      }));
      devices.sort((a,b) => a.created_ms - b.created_ms || a.record_id.localeCompare(b.record_id));
      return reply({now_ms:Date.now(), devices});
    }
    const match = /^\/admin\/devices\/([0-9a-f]{32})(\/rotate)?$/.exec(path);
    const create = path === '/admin/devices' && method === 'POST';
    const rotate = match?.[2] && method === 'POST';
    const remove = match && !match[2] && method === 'DELETE';
    const rename = match && !match[2] && method === 'PATCH';
    if (!create && !rotate && !remove && !rename) return fail(404, 'not_found');
    const oldKey = match && 'device:' + match[1];
    const old = oldKey && await this.store.get(oldKey);
    if (match && !old) return fail(404, 'not_found');
    const action = create ? 'create' : rename ? 'rename' : rotate ? 'rotate' : 'delete';
    const revision = old ? (old.revision ?? 1) + 1 : 1;
    if (old) {
      const expected = request.headers.get('if-match');
      if (!expected) return fail(428, 'revision_required');
      if (expected !== '"' + (old.revision ?? 1) + '"') {
        await this.commit(action, old.record_id, 'stale');
        return fail(412, 'stale_revision');
      }
    }
    let name = old?.name;
    if (create || rename) {
      name = deviceName(await request.json().catch(() => null));
      if (!name) return fail(400, 'invalid_name');
    }
    if (rename) {
      if (old.revoked) return fail(409, 'revoked');
      await this.commit(action, old.record_id, 'success', txn => txn.put(oldKey, {...old, name, revision}));
      return new Response(null, {status:204, headers});
    }
    if (create && (await this.store.list({prefix:'device:'})).size >= maxDevices) {
      return fail(409, 'limit_reached');
    }
    if (old) {
      // Deny new authentication before closing existing sessions. If closing fails,
      // keep the disabled record so the owner can retry without restoring its key.
      await this.commit(action, old.record_id, 'disabled', txn =>
        txn.put(oldKey, {...old, revision, revoked:true, fingerprint:null}));
      const closed = await managedRoom(this.bindings, old.device_id)
        .fetch('https://room.invalid/internal/revoke', {method:'POST'});
      if (!closed.ok) return fail(503, 'unavailable');
      if (remove) {
        await this.commit(action, old.record_id, 'success', txn => txn.delete(oldKey), true);
        return new Response(null, {status:204, headers});
      }
    }
    const bytes = random(32);
    const fingerprint = hex(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)));
    const device_id = fingerprint.slice(0, 32);
    const record_id = old?.record_id ?? hex(random(16));
    const created_ms = old?.created_ms ?? Date.now();
    const record = {device_id, record_id, name, created_ms, revision};
    await this.commit(action, record_id, 'success', async txn => {
      if (oldKey) await txn.delete(oldKey);
      await txn.put('device:' + device_id, {...record, fingerprint, revoked:false});
    }, !!old);
    return reply({...record, key:hex(bytes)}, 201);
  }
}
