// relay-v1 RelayRoom (M3 prototype): one Durable Object per device. The room
// manages the npc-side and mac-side WebSocket, verifies an HMAC-SHA256
// challenge-response handshake against the registered fingerprint hash (the
// device key itself is never stored or transmitted), routes frames per
// streamID in both directions, originates heartbeats every 5s and tears the
// room down after 15s without activity. One npc plus up to two macs share a
// room; a third mac gets 409. The mac welcome carries npcOnline and a
// firstStreamID. Each mac numbers its streams independently; the room maps
// them to unique npc-side numbers and restores the local number on the way
// back, so two macs may use the same id. An OPEN without a live peer answers
// RESET and never creates the stream. One authenticated mac leaving, failing
// its handshake or timing out resets only its own streams and leaves the npc
// and the other mac running; an authenticated npc leaving and revoke or
// rotation still close every side at once. The handshake requires the string
// protocol "nps/2" in the response; a missing, mistyped or outdated value
// denies that unauthenticated connection as incompatible without any
// downgrade, while the HMAC credential check stays unchanged.
import {DurableObject} from 'cloudflare:workers';
import {encodeFrame, decodeFrame, FLAGS} from './frames.mjs';
import {indexFor} from './device-index.mjs';
import {networkHeader, roomNetwork} from './npc-network.mjs';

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
    this.sides = new Map();     // 'npc' | 'mac1' | 'mac2' -> live side
    this.streams = new Map();   // npc-side streamID -> {mac, local} owner
    this.nextStreamID = 1;      // Don't reuse a previous Mac's IDs on a live NPC.
    this.heartbeatMs = positive(env.RELAY_HEARTBEAT_MS) || 5000;
    this.idleMs = positive(env.RELAY_IDLE_MS) || 15000;
    this.tick = Math.min(this.heartbeatMs, this.idleMs);
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (request.method === 'GET' && url.pathname === '/internal/status') {
      const npc = this.sides.get('npc');
      // sides.mac stays a boolean: any live mac counts as connected.
      const sides = {npc:this.alive(npc), mac:this.alive(this.sides.get('mac1')) || this.alive(this.sides.get('mac2'))};
      const includeNetwork = request.headers.get(networkHeader) === '1';
      const stored = npc?.authed ? null : await this.storage().get(
        includeNetwork ? ['lastNpc', 'lastNpcNetwork'] : ['lastNpc']);
      const last_seen_ms = npc?.authed ? npc.lastSeen : stored.get('lastNpc') ?? 0;
      const status = {sides, last_seen_ms};
      if (includeNetwork) status.npc_network = npc?.authed ? npc.network : stored.get('lastNpcNetwork') ?? null;
      return Response.json(status);
    }
    if (request.method === 'POST' && url.pathname === '/internal/revoke') {
      this.teardown(4003, 'revoked');
      await this.storage().delete(['lastNpc', 'lastNpcNetwork']);
      return new Response(null, {status:204});
    }
    const register = request.method === 'POST' && /^\/register\/([0-9a-f]{32})$/.exec(url.pathname);
    if (register) return this.register(register[1], request);
    const relay = /^\/relay\/([0-9a-f]{32})\/(npc|mac)$/.exec(url.pathname);
    if (request.method === 'GET' && relay && request.headers.get('Upgrade') === 'websocket') {
      const network = this.env.ADMIN_KEY && relay[2] === 'npc' ? roomNetwork(request) : null;
      return this.connect(relay[1], relay[2], network);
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

  connect(device_id, role, network) {
    // Two macs share one room; a third one is refused while both slots are busy.
    if (role === 'mac') role = this.sides.has('mac1') ? (this.sides.has('mac2') ? null : 'mac2') : 'mac1';
    if (!role || this.sides.has(role)) return new Response('role busy', {status: 409});
    if (!DEVICE_ID.test(device_id)) return new Response('bad request', {status: 400});
    const [client, server] = Object.values(new WebSocketPair());
    server.accept();
    const side = {
      role, device_id, network, socket: server, authed: false, dead: false,
      challenge: crypto.getRandomValues(new Uint8Array(32)),
      lastSeen: Date.now(), queue: Promise.resolve(),
    };
    if (role !== 'npc') side.streams = new Map();  // local streamID -> npc-side streamID
    this.sides.set(role, side);
    // A per-side promise chain keeps frame handling strictly ordered.
    server.addEventListener('message', event => {
      side.queue = side.queue.then(() => this.onMessage(side, event)).catch(() => this.drop(side, 4002, 'protocol'));
    });
    server.addEventListener('close', () => this.drop(side, 1000, 'closed'));
    server.addEventListener('error', () => this.drop(side, 1011, 'error'));
    server.send(JSON.stringify({type: 'challenge', protocol: 'nps/2', challenge: toBase64(side.challenge)}));
    this.arm();
    return new Response(null, {status: 101, webSocket: client});
  }

  storage() {
    // v5 exposes the DO storage on the state's storage namespace.
    return this.state.storage ?? this.state;
  }

  // A side counts as live when it authenticated, is still connected and stayed
  // fresh within the idle window.
  alive(side) {
    return !!side?.authed && !side.dead && Date.now() - side.lastSeen < this.idleMs;
  }

  async arm() {
    await this.storage().setAlarm(Date.now() + this.tick);
  }

  async alarm() {
    const now = Date.now();
    const pending = [];
    const stale = [];
    for (const side of this.sides.values()) {
      if (now - side.lastSeen >= this.idleMs) {
        if (side.authed) stale.push(side); else pending.push(side);
      }
      try { side.socket.send(encodeFrame(0, FLAGS.HEARTBEAT)); } catch { /* dropped below */ }
    }
    for (const side of pending) this.drop(side, 4000, 'idle');
    for (const side of stale) {
      // A timed-out mac leaves alone; a timed-out npc takes the whole room.
      if (side.role === 'npc') return this.teardown(4000, 'idle');
      this.drop(side, 4000, 'idle');
    }
    if (this.sides.size) await this.arm();
  }

  async onMessage(side, event) {
    if (side.dead) return;
    side.lastSeen = Date.now();
    if (typeof event.data === 'string') return this.onText(side, event.data);
    if (!side.authed) throw new Error('binary frame before welcome');
    this.onFrame(side, decodeFrame(event.data));
  }

  async onText(side, text) {
    if (side.authed) throw new Error('unexpected text frame');
    let message;
    try { message = JSON.parse(text); } catch { throw new Error('bad handshake json'); }
    if (typeof message !== 'object' || message === null || message.type !== 'response' || typeof message.response !== 'string') {
      throw new Error('bad handshake message');
    }
    // BUG-04: strict nps/2 compatibility, no downgrade. A missing, wrong-typed
    // or outdated protocol string rejects only this unauthenticated
    // connection; the credential check below stays unchanged.
    if (message.protocol !== 'nps/2') {
      side.socket.send(JSON.stringify({type: 'denied', reason: 'incompatible'}));
      this.drop(side, 4001, 'denied');
      return;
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
      if (this.env.ADMIN_KEY && side.role === 'npc') {
        // One snapshot per authenticated connection. Heartbeats only change lastSeen.
        this.state.waitUntil(this.storage().put({lastNpc:side.lastSeen, lastNpcNetwork:side.network}));
      }
      // The mac welcome reports whether the npc side is online and where the
      // mac starts numbering its own streams.
      const welcome = {type: 'welcome', protocol: 'nps/2', role: side.role};
      if (side.role !== 'npc') {
        welcome.role = 'mac';
        welcome.npcOnline = this.alive(this.sides.get('npc'));
        side.firstStreamID = this.nextStreamID;
        welcome.firstStreamID = side.firstStreamID;
      }
      side.socket.send(JSON.stringify(welcome));
    } else {
      side.socket.send(JSON.stringify({type: 'denied'}));
      this.drop(side, 4001, 'denied');
    }
  }

  onFrame(side, frame) {
    if (frame.flags === FLAGS.HEARTBEAT) {
      if (frame.streamID !== 0 || frame.payload.length !== 0) throw new Error('bad heartbeat');
      side.socket.send(encodeFrame(0, FLAGS.HEARTBEAT));
      return;
    }
    return side.role === 'npc' ? this.npcFrame(side, frame) : this.macFrame(side, frame);
  }

  // A mac speaks its own local stream numbers. They map to unique npc-side
  // numbers and back, so two macs may use the same local id without ever
  // seeing each other's streams.
  macFrame(side, frame) {
    const npc = this.sides.get('npc');
    const forward = (streamID) => {
      if (npc && npc.authed && !npc.dead) npc.socket.send(encodeFrame(streamID, frame.flags, frame.payload));
    };
    switch (frame.flags) {
      case FLAGS.OPEN:
        // A stream opens only towards a live npc, from the mac's own range and
        // not twice; anything else is refused without creating the stream.
        if (frame.streamID < side.firstStreamID || side.streams.has(frame.streamID) || !this.alive(npc)) {
          side.socket.send(encodeFrame(frame.streamID, FLAGS.RESET));
          return;
        }
        // Preserve small legacy IDs, but don't let a high local number exhaust
        // another client's shared sequence. Above 16 bits allocate densely.
        const global = frame.streamID <= 0xffff
          ? Math.max(this.nextStreamID, frame.streamID) : this.nextStreamID;
        if (global > 0xffffffff) {
          side.socket.send(encodeFrame(frame.streamID, FLAGS.RESET));
          return;
        }
        side.streams.set(frame.streamID, global);
        this.streams.set(global, {mac: side, local: frame.streamID});
        this.nextStreamID = global + 1;
        forward(global);
        return;
      case FLAGS.DATA:
      case FLAGS.ACK: {
        const npcID = side.streams.get(frame.streamID);
        if (npcID === undefined) {
          if (frame.flags === FLAGS.DATA) side.socket.send(encodeFrame(frame.streamID, FLAGS.RESET));
          return;
        }
        forward(npcID);
        return;
      }
      case FLAGS.CLOSE:
      case FLAGS.RESET: {
        const npcID = side.streams.get(frame.streamID);
        if (npcID !== undefined) {
          side.streams.delete(frame.streamID);
          this.streams.delete(npcID);
          forward(npcID);
        }
        return;
      }
    }
  }

  // The npc speaks npc-side stream numbers; every frame goes only to the
  // owning mac, restored to that mac's local number.
  npcFrame(side, frame) {
    const owner = this.streams.get(frame.streamID);
    const send = (target, streamID) => {
      if (!target?.authed || target.dead) return;
      try {
        target.socket.send(encodeFrame(streamID, frame.flags, frame.payload));
      } catch {
        // A closing Mac must never turn a reply into an NPC protocol error.
        this.drop(target, 1011, 'send failed');
      }
    };
    switch (frame.flags) {
      case FLAGS.OPEN:
        // An npc-originated OPEN has no owning mac: refuse it.
        side.socket.send(encodeFrame(frame.streamID, FLAGS.RESET));
        return;
      case FLAGS.DATA:
        if (!owner) {
          side.socket.send(encodeFrame(frame.streamID, FLAGS.RESET));
          return;
        }
        send(owner.mac, owner.local);
        return;
      case FLAGS.ACK:
        if (owner) send(owner.mac, owner.local);
        return;
      case FLAGS.CLOSE:
      case FLAGS.RESET:
        if (owner) {
          this.streams.delete(frame.streamID);
          if (owner.mac.streams) owner.mac.streams.delete(owner.local);
          send(owner.mac, owner.local);
        }
        return;
    }
  }

  drop(side, code, reason) {
    if (side.dead) return;
    if (this.env.ADMIN_KEY && side.authed && side.role === 'npc') this.state.waitUntil(this.storage().put('lastNpc', side.lastSeen));
    side.dead = true;
    this.sides.delete(side.role);
    try { side.socket.close(code, reason); } catch { /* already closed */ }
    // One authenticated mac leaving resets only its own streams and leaves the
    // npc (and its heartbeats) plus any other mac running; any other
    // authenticated side tears the room down.
    if (side.authed && side.role !== 'npc') return this.resetStreams(side);
    if (side.authed) this.teardown(1000, 'peer left');
  }

  // After one mac departed: the npc gets a RESET per npc-side stream number
  // and keeps the room until it leaves as well or goes stale.
  resetStreams(side) {
    const npc = this.sides.get('npc');
    for (const global of side.streams.values()) {
      this.streams.delete(global);
      if (npc && !npc.dead) try { npc.socket.send(encodeFrame(global, FLAGS.RESET)); } catch { /* closing */ }
    }
    side.streams.clear();
  }

  teardown(code, reason) {
    this.nextStreamID = 1;
    const sides = [...this.sides.values()];
    const npc = this.sides.get('npc');
    if (this.env.ADMIN_KEY && npc?.authed && code !== 4003) this.state.waitUntil(this.storage().put('lastNpc', npc.lastSeen));
    for (const side of sides) this.sides.delete(side.role);
    // The npc sees npc-side numbers, every mac its own local number.
    for (const [streamID, owner] of this.streams) {
      if (npc && npc.authed && !npc.dead) try { npc.socket.send(encodeFrame(streamID, FLAGS.RESET)); } catch { /* closing */ }
      if (owner.mac && owner.mac.authed && !owner.mac.dead) try { owner.mac.socket.send(encodeFrame(owner.local, FLAGS.RESET)); } catch { /* closing */ }
    }
    this.streams.clear();
    for (const side of sides) if (side.streams) side.streams.clear();
    for (const side of sides) if (!side.dead) {
      side.dead = true;
      try { side.socket.close(code, reason); } catch { /* closing */ }
    }
  }
}
