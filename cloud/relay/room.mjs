// relay-v1 RelayRoom (M3 prototype): one Durable Object per device. The room
// manages the npc-side and mac-side WebSocket, verifies an HMAC-SHA256
// challenge-response handshake against the registered fingerprint hash (the
// device key itself is never stored or transmitted), routes frames per
// streamID in both directions, originates heartbeats every 5s and tears the
// room down after 15s without activity.
import {DurableObject} from 'cloudflare:workers';
import {encodeFrame, decodeFrame, FLAGS} from './frames.mjs';
import {indexFor} from './device-index.mjs';

const DEVICE_ID = /^[0-9a-f]{32}$/;
const FINGERPRINT = /^[0-9a-f]{64}$/;

function positive(value) {
  return typeof value === 'number' && Number.isSafeInteger(value) && value > 0 ? value : 0;
}
function fromHex(hex) {
  const bytes = new Uint8Array(hex.length / 2);
  for (let i = 0; i < bytes.length; i++) bytes[i] = Number.parseInt(hex.slice(2 * i, 2 * i + 2), 16);
  return bytes;
}
function toBase64(bytes) {
  let text = '';
  for (const byte of bytes) text += String.fromCharCode(byte);
  return btoa(text);
}
function fromBase64(text) {
  const binary = atob(text);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}
async function hmac(secret, data) {
  const key = await crypto.subtle.importKey('raw', secret, {name: 'HMAC', hash: 'SHA-256'}, false, ['sign']);
  return new Uint8Array(await crypto.subtle.sign('HMAC', key, data));
}
function constantTimeEqual(a, b) {
  if (a.length !== b.length) return false;
  let difference = 0;
  for (let i = 0; i < a.length; i++) difference |= a[i] ^ b[i];
  return difference === 0;
}

export class RelayRoom extends DurableObject {
  constructor(state, env) {
    super(state, env);
    this.state = state;
    this.env = env;
    this.registry = new Map();  // device_id -> fingerprint hash bytes, never the key
    this.sides = new Map();     // 'npc' | 'mac' -> live side
    this.streams = new Set();   // streamIDs currently open between both sides
    this.heartbeatMs = positive(env.RELAY_HEARTBEAT_MS) || 5000;
    this.idleMs = positive(env.RELAY_IDLE_MS) || 15000;
    this.tick = Math.min(this.heartbeatMs, this.idleMs);
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (request.method === 'GET' && url.pathname === '/internal/status') {
      const now = Date.now();
      const alive = side => !!side?.authed && !side.dead && now - side.lastSeen < this.idleMs;
      const npc = this.sides.get('npc');
      const sides = {npc:alive(npc), mac:alive(this.sides.get('mac'))};
      const last_seen_ms = npc?.authed ? npc.lastSeen : (await this.storage().get('lastNpc')) ?? 0;
      return Response.json({sides, last_seen_ms});
    }
    if (request.method === 'POST' && url.pathname === '/internal/revoke') {
      this.teardown(4003, 'revoked');
      await this.storage().delete('lastNpc');
      return new Response(null, {status:204});
    }
    const register = request.method === 'POST' && /^\/register\/([0-9a-f]{32})$/.exec(url.pathname);
    if (register) return this.register(register[1], request);
    const relay = /^\/relay\/([0-9a-f]{32})\/(npc|mac)$/.exec(url.pathname);
    if (request.method === 'GET' && relay && request.headers.get('Upgrade') === 'websocket') {
      return this.connect(relay[1], relay[2]);
    }
    return new Response('not found', {status: 404});
  }

  async register(device_id, request) {
    let body;
    try { body = await request.json(); } catch { return new Response('bad request', {status: 400}); }
    if (typeof body !== 'object' || body === null || typeof body.fingerprint !== 'string' || !FINGERPRINT.test(body.fingerprint)) {
      return new Response('bad request', {status: 400});
    }
    if (!DEVICE_ID.test(device_id)) return new Response('bad request', {status: 400});
    this.registry.set(device_id, fromHex(body.fingerprint));
    // The hash survives eviction and teardown; only explicit revocation removes it.
    await this.storage().put('fp:' + device_id, body.fingerprint);
    return new Response(null, {status: 204});
  }

  connect(device_id, role) {
    if (this.sides.has(role)) return new Response('role busy', {status: 409});
    if (!DEVICE_ID.test(device_id)) return new Response('bad request', {status: 400});
    const [client, server] = Object.values(new WebSocketPair());
    server.accept();
    const side = {
      role, device_id, socket: server, authed: false, dead: false,
      challenge: crypto.getRandomValues(new Uint8Array(32)),
      lastSeen: Date.now(), queue: Promise.resolve(),
    };
    this.sides.set(role, side);
    // A per-side promise chain keeps frame handling strictly ordered.
    server.addEventListener('message', event => {
      side.queue = side.queue.then(() => this.onMessage(side, event)).catch(() => this.drop(side, 4002, 'protocol'));
    });
    server.addEventListener('close', () => this.drop(side, 1000, 'closed'));
    server.addEventListener('error', () => this.drop(side, 1011, 'error'));
    server.send(JSON.stringify({type: 'challenge', challenge: toBase64(side.challenge)}));
    this.arm();
    return new Response(null, {status: 101, webSocket: client});
  }

  storage() {
    // v5 exposes the DO storage on the state's storage namespace.
    return this.state.storage ?? this.state;
  }

  async arm() {
    await this.storage().setAlarm(Date.now() + this.tick);
  }

  async alarm() {
    const now = Date.now();
    let stale = false;
    const pending = [];
    for (const side of this.sides.values()) {
      if (now - side.lastSeen >= this.idleMs) {
        if (side.authed) stale = true; else pending.push(side);
      }
      try { side.socket.send(encodeFrame(0, FLAGS.HEARTBEAT)); } catch { /* dropped below */ }
    }
    for (const side of pending) this.drop(side, 4000, 'idle');
    if (stale) return this.teardown(4000, 'idle');
    if (this.sides.size) await this.arm();
  }

  async onMessage(side, event) {
    if (side.dead) return;
    side.lastSeen = Date.now();
    if (typeof event.data === 'string') return this.onText(side, event.data);
    if (!side.authed) throw new Error('binary frame before welcome');
    this.onFrame(side, decodeFrame(event.data), event.data);
  }

  async onText(side, text) {
    if (side.authed) throw new Error('unexpected text frame');
    let message;
    try { message = JSON.parse(text); } catch { throw new Error('bad handshake json'); }
    if (typeof message !== 'object' || message === null || message.type !== 'response' || typeof message.response !== 'string') {
      throw new Error('bad handshake message');
    }
    let answer = null;
    try { answer = fromBase64(message.response); } catch { /* denied below */ }
    let secret;
    if (this.env.ADMIN_KEY) {
      // Managed rooms must re-check the authoritative record on every handshake.
      const result = await indexFor(this.env).fetch('https://index.invalid/internal/credential/' + side.device_id);
      if (result.ok) secret = fromHex((await result.json()).fingerprint);
    } else {
      secret = this.registry.get(side.device_id);
    }
    if (!this.env.ADMIN_KEY && !secret) {
      const stored = await this.storage().get('fp:' + side.device_id);
      if (typeof stored === 'string' && FINGERPRINT.test(stored)) {
        secret = fromHex(stored);
        this.registry.set(side.device_id, secret);
      }
    }
    const expected = secret ? await hmac(secret, side.challenge) : null;
    if (side.dead || this.sides.get(side.role) !== side) return;
    if (answer && expected && constantTimeEqual(answer, expected)) {
      side.authed = true;
      if (this.env.ADMIN_KEY && side.role === 'npc') this.state.waitUntil(this.storage().put('lastNpc', side.lastSeen));
      side.socket.send(JSON.stringify({type: 'welcome', role: side.role}));
    } else {
      side.socket.send(JSON.stringify({type: 'denied'}));
      this.drop(side, 4001, 'denied');
    }
  }

  onFrame(side, frame, raw) {
    const peer = this.sides.get(side.role === 'npc' ? 'mac' : 'npc');
    const forward = () => { if (peer?.authed && !peer.dead) peer.socket.send(raw); };
    switch (frame.flags) {
      case FLAGS.HEARTBEAT:
        if (frame.streamID !== 0 || frame.payload.length !== 0) throw new Error('bad heartbeat');
        side.socket.send(encodeFrame(0, FLAGS.HEARTBEAT));
        return;
      case FLAGS.OPEN:
        if (this.streams.has(frame.streamID)) side.socket.send(encodeFrame(frame.streamID, FLAGS.RESET));
        else { this.streams.add(frame.streamID); forward(); }
        return;
      case FLAGS.DATA:
        if (!this.streams.has(frame.streamID)) side.socket.send(encodeFrame(frame.streamID, FLAGS.RESET));
        else forward();
        return;
      case FLAGS.CLOSE:
      case FLAGS.RESET:
        if (this.streams.delete(frame.streamID)) forward();
        return;
      case FLAGS.ACK:
        forward();
        return;
    }
  }

  drop(side, code, reason) {
    if (side.dead) return;
    if (this.env.ADMIN_KEY && side.authed && side.role === 'npc') this.state.waitUntil(this.storage().put('lastNpc', side.lastSeen));
    side.dead = true;
    this.sides.delete(side.role);
    try { side.socket.close(code, reason); } catch { /* already closed */ }
    // Losing an authenticated side resets every stream and closes the room.
    if (side.authed) this.teardown(1000, 'peer left');
  }

  teardown(code, reason) {
    const sides = [...this.sides.values()];
    const npc = this.sides.get('npc');
    if (this.env.ADMIN_KEY && npc?.authed && code !== 4003) this.state.waitUntil(this.storage().put('lastNpc', npc.lastSeen));
    for (const side of sides) this.sides.delete(side.role);
    for (const streamID of this.streams) {
      const reset = encodeFrame(streamID, FLAGS.RESET);
      for (const side of sides) if (side.authed && !side.dead) try { side.socket.send(reset); } catch { /* closing */ }
    }
    this.streams.clear();
    for (const side of sides) if (!side.dead) {
      side.dead = true;
      try { side.socket.close(code, reason); } catch { /* closing */ }
    }
  }
}
