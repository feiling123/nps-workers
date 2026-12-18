// Contract tests for the relay-v1 prototype (M3): frame codec, HMAC-SHA256
// handshake, chunked bidirectional data with reassembly, stream RESET, side
// departure and idle teardown. Everything runs locally through the Miniflare
// from cloud/deploy/node_modules; no network, no deployment, synthetic keys.
import test from 'node:test';
import assert from 'node:assert/strict';
import {makeRelay} from './local-fixture.mjs';
import {ingressNetwork, roomNetwork, withIngressNetwork} from './npc-network.mjs';
import {encodeFrame, decodeFrame, FLAGS} from './frames.mjs';

const ORIGIN = 'https://relay.test';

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
function sleep(ms) {
  return new Promise(resolve => setTimeout(resolve, ms));
}
function withTimeout(promise, ms, label) {
  return Promise.race([promise, new Promise((_, reject) => setTimeout(() => reject(new Error('timeout: ' + label)), ms))]);
}

// One persistent queue per socket so frames arriving between reads are kept.
const channels = new WeakMap();
function channelFor(ws) {
  let next = channels.get(ws);
  if (!next) {
    const pending = [];
    const waiters = [];
    ws.addEventListener('message', event => {
      if (waiters.length) waiters.shift().resolve(event.data);
      else pending.push(event.data);
    });
    ws.addEventListener('close', event => {
      for (const waiter of waiters.splice(0)) waiter.reject(new Error(`socket closed (${event.code})`));
    });
    next = () => pending.length ? Promise.resolve(pending.shift())
      : new Promise((resolve, reject) => waiters.push({resolve, reject}));
    next.pending = () => pending.length;
    channels.set(ws, next);
  }
  return next;
}
async function nextText(ws) {
  for (;;) {
    const data = await withTimeout(channelFor(ws)(), 5000, 'text frame');
    if (typeof data === 'string') return data;
  }
}
async function nextFrame(ws, skipHeartbeat = false) {
  for (;;) {
    const data = await withTimeout(channelFor(ws)(), 5000, 'frame');
    if (typeof data === 'string') continue;
    const frame = decodeFrame(data);
    if (skipHeartbeat && frame.flags === FLAGS.HEARTBEAT) continue;
    return frame;
  }
}
function onceClose(ws) {
  return new Promise(resolve => ws.addEventListener('close', event => resolve(event), {once: true}));
}
function concat(chunks) {
  const merged = new Uint8Array(chunks.reduce((total, chunk) => total + chunk.length, 0));
  let offset = 0;
  for (const chunk of chunks) { merged.set(chunk, offset); offset += chunk.length; }
  return merged;
}
async function syntheticDevice() {
  const key = crypto.getRandomValues(new Uint8Array(32));
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', key));
  const fingerprint = [...digest].map(byte => byte.toString(16).padStart(2, '0')).join('');
  return {key, fingerprint, device_id: fingerprint.slice(0, 32)};
}

async function connect(mf, device_id, role) {
  const response = await mf.dispatchFetch(`${ORIGIN}/relay/${device_id}/${role}`, {headers: {Upgrade: 'websocket'}});
  assert.equal(response.status, 101);
  const ws = response.webSocket;
  ws.accept();
  channelFor(ws);  // attach the queue before any frame can arrive
  return ws;
}
async function register(mf, material) {
  const response = await mf.dispatchFetch(`${ORIGIN}/register/${material.device_id}`,
    {method: 'POST', body: JSON.stringify({fingerprint: material.fingerprint})});
  assert.equal(response.status, 204);
}
async function answerChallenge(ws, fingerprint) {
  const challenge = JSON.parse(await nextText(ws));
  assert.equal(challenge.type, 'challenge');
  assert.equal(challenge.protocol, 'nps/2');
  const answer = await hmac(fromHex(fingerprint), fromBase64(challenge.challenge));
  ws.send(JSON.stringify({type: 'response', protocol: 'nps/2', response: toBase64(answer)}));
  const welcome = JSON.parse(await nextText(ws));
  assert.equal(welcome.type, 'welcome');
  assert.equal(welcome.protocol, 'nps/2');
  return welcome;
}
async function pair(mf, material) {
  await register(mf, material);
  const npc = await connect(mf, material.device_id, 'npc');
  const mac = await connect(mf, material.device_id, 'mac');
  await answerChallenge(npc, material.fingerprint);
  await answerChallenge(mac, material.fingerprint);
  return {npc, mac};
}

test('relay-v1 codec roundtrips every flag and rejects malformed frames', () => {
  const payload = crypto.getRandomValues(new Uint8Array(1234));
  for (const flag of Object.values(FLAGS)) {
    const frame = encodeFrame(0x01020304, flag, flag === FLAGS.HEARTBEAT ? new Uint8Array(0) : payload);
    const decoded = decodeFrame(frame);
    assert.equal(decoded.streamID, 0x01020304);
    assert.equal(decoded.flags, flag);
    assert.deepEqual(decoded.payload, flag === FLAGS.HEARTBEAT ? new Uint8Array(0) : payload);
  }
  assert.deepEqual([...encodeFrame(0x01020304, FLAGS.DATA).slice(0, 4)], [1, 2, 3, 4]);
  assert.equal(encodeFrame(1, FLAGS.DATA, new Uint8Array(65535)).length, 7 + 65535);
  assert.throws(() => encodeFrame(0x100000000, FLAGS.DATA), /streamID/);
  assert.throws(() => encodeFrame(-1, FLAGS.DATA), /streamID/);
  assert.throws(() => encodeFrame(1, 0x40), /flags/);
  assert.throws(() => encodeFrame(1, FLAGS.DATA, new Uint8Array(65536)), /payload/);
  assert.throws(() => decodeFrame(new Uint8Array(6)), /truncated/);
  assert.throws(() => decodeFrame(new Uint8Array([0, 0, 0, 1, 0x40, 0, 0])), /flags/);
  assert.throws(() => decodeFrame(encodeFrame(1, FLAGS.DATA, new Uint8Array(10)).slice(0, 12)), /length/);
});

test('handshake, chunked bidirectional data, ack and clean close', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 60000, RELAY_IDLE_MS: 30000});
  try {
    const material = await syntheticDevice();
    const {npc, mac} = await pair(mf, material);
    mac.send(encodeFrame(7, FLAGS.OPEN));
    const opened = await nextFrame(npc);
    assert.equal(opened.flags, FLAGS.OPEN);
    assert.equal(opened.streamID, 7);
    // 200 KiB payload in four DATA frames, reassembled on the npc side.
    const payload = new Uint8Array(200000);
    for (let offset = 0; offset < payload.length; offset += 65536) {
      crypto.getRandomValues(payload.subarray(offset, Math.min(offset + 65536, payload.length)));
    }
    let chunks = 0;
    for (let offset = 0; offset < payload.length; offset += 65535) {
      mac.send(encodeFrame(7, FLAGS.DATA, payload.subarray(offset, Math.min(offset + 65535, payload.length))));
      chunks++;
    }
    const received = [];
    for (let i = 0; i < chunks; i++) {
      const frame = await nextFrame(npc);
      assert.equal(frame.flags, FLAGS.DATA);
      assert.equal(frame.streamID, 7);
      received.push(frame.payload);
    }
    assert.deepEqual(concat(received), payload);
    // The npc side answers on the same stream.
    npc.send(encodeFrame(7, FLAGS.DATA, new Uint8Array([1, 2, 3])));
    const answer = await nextFrame(mac);
    assert.deepEqual(answer.payload, new Uint8Array([1, 2, 3]));
    // ACK frames are forwarded unchanged.
    mac.send(encodeFrame(7, FLAGS.ACK));
    assert.equal((await nextFrame(npc)).flags, FLAGS.ACK);
    // A clean close removes the stream; later data is refused with RESET.
    mac.send(encodeFrame(7, FLAGS.CLOSE));
    const closed = await nextFrame(npc);
    assert.equal(closed.flags, FLAGS.CLOSE);
    mac.send(encodeFrame(7, FLAGS.DATA, new Uint8Array([9])));
    const refused = await nextFrame(mac);
    assert.equal(refused.flags, FLAGS.RESET);
    assert.equal(refused.streamID, 7);
  } finally { await mf.dispose(); }
});

test('duplicate open, unknown streams and far-end reset are refused', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 60000, RELAY_IDLE_MS: 30000});
  try {
    const material = await syntheticDevice();
    const {npc, mac} = await pair(mf, material);
    mac.send(encodeFrame(3, FLAGS.OPEN));
    assert.equal((await nextFrame(npc)).flags, FLAGS.OPEN);
    mac.send(encodeFrame(3, FLAGS.OPEN));
    const duplicate = await nextFrame(mac);
    assert.equal(duplicate.flags, FLAGS.RESET);
    assert.equal(duplicate.streamID, 3);
    npc.send(encodeFrame(99, FLAGS.DATA, new Uint8Array([1])));
    const unknown = await nextFrame(npc);
    assert.equal(unknown.flags, FLAGS.RESET);
    assert.equal(unknown.streamID, 99);
    npc.send(encodeFrame(3, FLAGS.RESET));
    const torn = await nextFrame(mac);
    assert.equal(torn.flags, FLAGS.RESET);
    assert.equal(torn.streamID, 3);
    mac.send(encodeFrame(3, FLAGS.DATA, new Uint8Array([1])));
    const refused = await nextFrame(mac);
    assert.equal(refused.flags, FLAGS.RESET);
    assert.equal(refused.streamID, 3);
  } finally { await mf.dispose(); }
});

test('a departing side resets every stream and closes the room', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 60000, RELAY_IDLE_MS: 30000});
  try {
    const material = await syntheticDevice();
    const {npc, mac} = await pair(mf, material);
    for (const streamID of [5, 6]) {
      mac.send(encodeFrame(streamID, FLAGS.OPEN));
      assert.equal((await nextFrame(npc)).flags, FLAGS.OPEN);
    }
    const macClosed = withTimeout(onceClose(mac), 5000, 'peer close');
    npc.close();
    const first = await nextFrame(mac);
    assert.equal(first.flags, FLAGS.RESET);
    assert.equal(first.streamID, 5);
    const second = await nextFrame(mac);
    assert.equal(second.flags, FLAGS.RESET);
    assert.equal(second.streamID, 6);
    assert.equal((await macClosed).code, 1000);
  } finally { await mf.dispose(); }
});

test('wrong material, unregistered devices and protocol violations fail closed', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 60000, RELAY_IDLE_MS: 30000});
  try {
    const material = await syntheticDevice();
    await register(mf, material);
    // Registered device, but the answer signs a different secret.
    const impostor = await connect(mf, material.device_id, 'npc');
    const impostorClosed = withTimeout(onceClose(impostor), 5000, 'denied close');
    const challenge = JSON.parse(await nextText(impostor));
    assert.equal(challenge.type, 'challenge');
    const wrong = await hmac(crypto.getRandomValues(new Uint8Array(32)), fromBase64(challenge.challenge));
    impostor.send(JSON.stringify({type: 'response', protocol: 'nps/2', response: toBase64(wrong)}));
    assert.equal(JSON.parse(await nextText(impostor)).type, 'denied');
    assert.equal((await impostorClosed).code, 4001);
    // Unregistered device: no secret on record, the handshake cannot succeed.
    const stranger = await syntheticDevice();
    const strangerSocket = await connect(mf, stranger.device_id, 'mac');
    const strangerClosed = withTimeout(onceClose(strangerSocket), 5000, 'stranger close');
    const strangerChallenge = JSON.parse(await nextText(strangerSocket));
    const answer = await hmac(fromHex(stranger.fingerprint), fromBase64(strangerChallenge.challenge));
    strangerSocket.send(JSON.stringify({type: 'response', protocol: 'nps/2', response: toBase64(answer)}));
    assert.equal(JSON.parse(await nextText(strangerSocket)).type, 'denied');
    assert.equal((await strangerClosed).code, 4001);
    // Binary frames before the welcome are a protocol violation.
    const early = await connect(mf, material.device_id, 'npc');
    const earlyClosed = withTimeout(onceClose(early), 5000, 'protocol close');
    early.send(encodeFrame(1, FLAGS.DATA, new Uint8Array([1])));
    assert.equal((await earlyClosed).code, 4002);
    // Two live macs may share one room; a third mac connection is refused.
    const holder = await connect(mf, material.device_id, 'mac');
    await answerChallenge(holder, material.fingerprint);
    const second = await connect(mf, material.device_id, 'mac');
    await answerChallenge(second, material.fingerprint);
    const busy = await mf.dispatchFetch(`${ORIGIN}/relay/${material.device_id}/mac`, {headers: {Upgrade: 'websocket'}});
    assert.equal(busy.status, 409);
    second.close();
    holder.close();
  } finally { await mf.dispose(); }
});

test('handshakes without the nps/2 protocol are denied as incompatible', async () => {
  const mf = makeRelay();
  try {
    const material = await syntheticDevice();
    await register(mf, material);
    // A missing, outdated or wrongly typed protocol string rejects the
    // unauthenticated connection without any downgrade.
    for (const protocol of [undefined, 'nps/1', 2, null]) {
      const mac = await connect(mf, material.device_id, 'mac');
      const closed = withTimeout(onceClose(mac), 5000, 'incompatible close');
      const challenge = JSON.parse(await nextText(mac));
      assert.equal(challenge.protocol, 'nps/2');
      const proof = await hmac(fromHex(material.fingerprint), fromBase64(challenge.challenge));
      mac.send(JSON.stringify({type: 'response', response: toBase64(proof), ...(protocol === undefined ? {} : {protocol})}));
      const denied = JSON.parse(await nextText(mac));
      assert.equal(denied.type, 'denied');
      assert.equal(denied.reason, 'incompatible');
      assert.equal((await closed).code, 4001);
    }
    // With the right protocol, wrong credentials still fail on the credentials alone.
    const impostor = await connect(mf, material.device_id, 'mac');
    const impostorClosed = withTimeout(onceClose(impostor), 5000, 'denied close');
    const challenge = JSON.parse(await nextText(impostor));
    const wrong = await hmac(crypto.getRandomValues(new Uint8Array(32)), fromBase64(challenge.challenge));
    impostor.send(JSON.stringify({type: 'response', protocol: 'nps/2', response: toBase64(wrong)}));
    const denial = JSON.parse(await nextText(impostor));
    assert.equal(denial.type, 'denied');
    assert.equal(denial.reason, undefined);
    assert.equal((await impostorClosed).code, 4001);
    // A compatible handshake still succeeds and the welcome carries the version.
    const good = await connect(mf, material.device_id, 'mac');
    const welcome = await answerChallenge(good, material.fingerprint);
    assert.equal(welcome.protocol, 'nps/2');
  } finally { await mf.dispose(); }
});

test('landing page, configured page and strict relay routes coexist', async () => {
  const plain = makeRelay();
  try {
    const response = await plain.dispatchFetch(`${ORIGIN}/`);
    assert.equal(response.status, 200);
    assert.match(response.headers.get('content-type') || '', /text\/html/);
    const body = await response.text();
    assert.match(body, /nps \u4e2d\u7ee7\u7aef\u70b9/);
    assert.match(body, /\/relay\/&lt;device_id&gt;\/npc/);
    assert.match(body, /POST \/register\/&lt;device_id&gt;/);
    // /relay and /register keep their original strict behavior.
    assert.equal((await plain.dispatchFetch(`${ORIGIN}/relay/${'a'.repeat(32)}/npc`)).status, 404);
    assert.equal((await plain.dispatchFetch(`${ORIGIN}/register/${'a'.repeat(32)}`)).status, 404);
  } finally { await plain.dispose(); }
  const custom = makeRelay({PAGE_HTML: '<!DOCTYPE html><p>\u81ea\u5b9a\u4e49\u9875\u9762 nps</p>'});
  try {
    const response = await custom.dispatchFetch(`${ORIGIN}/anything`);
    assert.equal(response.status, 200);
    assert.match(response.headers.get('content-type') || '', /text\/html/);
    assert.equal(await response.text(), '<!DOCTYPE html><p>\u81ea\u5b9a\u4e49\u9875\u9762 nps</p>');
    // The landing page route does not disturb the relay upgrade path.
    const material = await syntheticDevice();
    const {npc, mac} = await pair(custom, material);
    mac.send(encodeFrame(2, FLAGS.OPEN));
    assert.equal((await nextFrame(npc)).flags, FLAGS.OPEN);
    npc.send(encodeFrame(2, FLAGS.DATA, new Uint8Array([5])));
    assert.deepEqual((await nextFrame(mac)).payload, new Uint8Array([5]));
  } finally { await custom.dispose(); }
});

test('PAGE_TARGET proxies paths, queries, bodies and headers without following redirects', async () => {
  const upstream = [];
  const mf = makeRelay({PAGE_TARGET: 'https://upstream.test/'}, async request => {
    const url = new URL(request.url);
    upstream.push({path: url.pathname + url.search, method: request.method,
      marker: request.headers.get('x-marker'), host: request.headers.get('host')});
    if (url.pathname === '/moved') {
      return new Response(null, {status: 301, headers: {location: 'https://upstream.test/landing'}});
    }
    return new Response('upstream:' + url.pathname + ':' + await request.text(), {headers: {'content-type': 'text/plain'}});
  });
  try {
    const response = await mf.dispatchFetch(`${ORIGIN}/page/echo?x=1&y=\u4e2d\u6587`,
      {method: 'POST', headers: {'x-marker': 'relay-marker'}, body: 'hello'});
    assert.equal(response.status, 200);
    assert.equal(await response.text(), 'upstream:/page/echo:hello');
    assert.deepEqual(upstream, [{path: '/page/echo?x=1&y=%E4%B8%AD%E6%96%87', method: 'POST',
      marker: 'relay-marker', host: 'upstream.test'}]);
    const redirect = await mf.dispatchFetch(`${ORIGIN}/moved`, {redirect: 'manual'});
    assert.equal(redirect.status, 301);
    assert.equal(redirect.headers.get('location'), 'https://upstream.test/landing');
  } finally { await mf.dispose(); }
});

test('OPEN without a live peer is refused with RESET', async () => {
  const mf = makeRelay();
  try {
    const device = await syntheticDevice();
    await register(mf, device);
    const mac = await connect(mf, device.device_id, 'mac');
    const welcome = await answerChallenge(mac, device.fingerprint);
    assert.equal(welcome.role, 'mac');
    assert.equal(welcome.npcOnline, false);
    // Without an npc the OPEN is refused and the stream is never created.
    mac.send(encodeFrame(1, FLAGS.OPEN));
    const refused = await nextFrame(mac);
    assert.equal(refused.flags, FLAGS.RESET);
    assert.equal(refused.streamID, 1);
    // A connected but unauthenticated npc is still not a live peer.
    const npc = await connect(mf, device.device_id, 'npc');
    mac.send(encodeFrame(1, FLAGS.OPEN));
    const unauthed = await nextFrame(mac);
    assert.equal(unauthed.flags, FLAGS.RESET);
    assert.equal(unauthed.streamID, 1);
    // Once the npc authenticated, the same stream id opens and carries data.
    await answerChallenge(npc, device.fingerprint);
    mac.send(encodeFrame(1, FLAGS.OPEN));
    const opened = await nextFrame(npc);
    assert.equal(opened.flags, FLAGS.OPEN);
    assert.equal(opened.streamID, 1);
    mac.send(encodeFrame(1, FLAGS.DATA, new Uint8Array([5])));
    assert.deepEqual((await nextFrame(npc)).payload, new Uint8Array([5]));
  } finally { await mf.dispose(); }
});

test('the mac welcome reports a live npc and streams open immediately', async () => {
  const mf = makeRelay();
  try {
    const material = await syntheticDevice();
    await register(mf, material);
    const npc = await connect(mf, material.device_id, 'npc');
    await answerChallenge(npc, material.fingerprint);
    const mac = await connect(mf, material.device_id, 'mac');
    const welcome = await answerChallenge(mac, material.fingerprint);
    assert.equal(welcome.role, 'mac');
    assert.equal(welcome.npcOnline, true);
    mac.send(encodeFrame(2, FLAGS.OPEN));
    const opened = await nextFrame(npc);
    assert.equal(opened.flags, FLAGS.OPEN);
    assert.equal(opened.streamID, 2);
    mac.send(encodeFrame(2, FLAGS.DATA, new Uint8Array([9])));
    assert.deepEqual((await nextFrame(npc)).payload, new Uint8Array([9]));
  } finally { await mf.dispose(); }
});

test('an authenticated mac leaving resets streams but keeps the npc waiting', async () => {
  const mf = makeRelay();
  try {
    const material = await syntheticDevice();
    const {npc, mac} = await pair(mf, material);
    for (const streamID of [11, 12]) {
      mac.send(encodeFrame(streamID, FLAGS.OPEN));
      assert.equal((await nextFrame(npc)).flags, FLAGS.OPEN);
    }
    mac.close();
    // Every stream is reset for the npc, but the npc itself stays connected.
    for (const streamID of [11, 12]) {
      const reset = await nextFrame(npc, true);
      assert.equal(reset.flags, FLAGS.RESET);
      assert.equal(reset.streamID, streamID);
    }
    // The healthy npc keeps answering heartbeats while waiting for the next mac.
    npc.send(encodeFrame(0, FLAGS.HEARTBEAT));
    assert.equal((await nextFrame(npc)).flags, FLAGS.HEARTBEAT);
    const next = await connect(mf, material.device_id, 'mac');
    const welcome = await answerChallenge(next, material.fingerprint);
    assert.equal(welcome.npcOnline, true);
    assert.equal(welcome.firstStreamID, 13);
    next.send(encodeFrame(11, FLAGS.OPEN));
    assert.equal((await nextFrame(next, true)).flags, FLAGS.RESET);
    npc.send(encodeFrame(11, FLAGS.ACK));
    next.send(encodeFrame(13, FLAGS.OPEN));
    const reopened = await nextFrame(npc, true);
    assert.equal(reopened.flags, FLAGS.OPEN);
    assert.equal(reopened.streamID, 13);
    npc.send(encodeFrame(13, FLAGS.ACK));
    assert.equal((await nextFrame(next, true)).streamID, 13);
    next.send(encodeFrame(13, FLAGS.DATA, new Uint8Array([7])));
    assert.deepEqual((await nextFrame(npc, true)).payload, new Uint8Array([7]));
  } finally { await mf.dispose(); }
});

test('management requests and credentials stay out of the landing site', async () => {
  const seen = [];
  const mf = makeRelay({PAGE_TARGET: 'https://upstream.test'}, async request => {
    seen.push(request.headers);
    return new Response('ok');
  });
  try {
    const headers = {Authorization:'Bearer test-only', Cookie:'test=synthetic',
      'Proxy-Authorization':'test-only', 'Cf-Access-Jwt-Assertion':'test-only'};
    for (const path of ['/admin', '/admin/devices', '/internal/status', '/internal/revoke']) {
      const res = await mf.dispatchFetch(ORIGIN + path, {method:'POST', headers, body:'test'});
      assert.equal(res.status, 404);
    }
    assert.equal(seen.length, 0);
    assert.equal((await mf.dispatchFetch(ORIGIN + '/', {headers})).status, 200);
    assert.equal(seen.length, 1);
    for (const name of Object.keys(headers)) assert.equal(seen[0].has(name), false);
  } finally { await mf.dispose(); }
});

test('registered fingerprints survive durable object eviction', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 60000, RELAY_IDLE_MS: 30000});
  try {
    const material = await syntheticDevice();
    await register(mf, material);
    const npc = await connect(mf, material.device_id, 'npc');
    await answerChallenge(npc, material.fingerprint);
    npc.close();
    // A fresh instance starts with an empty memory registry; only the
    // storage copy of the fingerprint hash can satisfy the handshake.
    await mf.unsafeEvictDurableObject('relay', 'RelayRoom', {name: material.device_id, webSockets: 'close'});
    const mac = await connect(mf, material.device_id, 'mac');
    await answerChallenge(mac, material.fingerprint);
  } finally { await mf.dispose(); }
});

test('heartbeats keep the room alive and inactivity tears it down', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 100, RELAY_IDLE_MS: 300});
  try {
    const material = await syntheticDevice();
    const {npc, mac} = await pair(mf, material);
    // The room originates heartbeats every 100ms; clients answer to stay fresh.
    const deadline = Date.now() + 500;
    while (Date.now() < deadline) {
      npc.send(encodeFrame(0, FLAGS.HEARTBEAT));
      mac.send(encodeFrame(0, FLAGS.HEARTBEAT));
      await sleep(60);
    }
    // Still alive: a stream works after the heartbeat phase.
    mac.send(encodeFrame(4, FLAGS.OPEN));
    assert.equal((await nextFrame(npc, true)).flags, FLAGS.OPEN);
    npc.send(encodeFrame(4, FLAGS.DATA, new Uint8Array([7])));
    assert.deepEqual((await nextFrame(mac, true)).payload, new Uint8Array([7]));
    // Stop answering: both sockets are closed by the idle sweep.
    const npcClosed = withTimeout(onceClose(npc), 3000, 'npc idle close');
    const macClosed = withTimeout(onceClose(mac), 3000, 'mac idle close');
    assert.equal((await npcClosed).code, 4000);
    assert.equal((await macClosed).code, 4000);
  } finally { await mf.dispose(); }
});

function management(mf, token, base = '/admin/devices') {
  return async (method, suffix = '', data, revision) => {
    const res = await mf.dispatchFetch(ORIGIN + base + suffix, {
      method, headers:{Authorization:'Bearer ' + token, 'content-type':'application/json',
        ...(revision === undefined ? {} : {'If-Match':JSON.stringify(String(revision))})},
      body:data === undefined ? undefined : JSON.stringify(data)
    });
    assert.equal(res.headers.get('cache-control'), 'no-store');
    return {status:res.status, body:res.status === 204 ? null : await res.json()};
  };
}
async function credential(device) {
  assert.match(device.key, /^[0-9a-f]{64}$/);
  const digest = await crypto.subtle.digest('SHA-256', fromHex(device.key));
  const fingerprint = Buffer.from(digest).toString('hex');
  assert.equal(device.device_id, fingerprint.slice(0,32));
  return fingerprint;
}
async function expectDenied(mf, id, secret) {
  const ws = await connect(mf, id, 'npc');
  const challenge = JSON.parse(await nextText(ws));
  const proof = await hmac(fromHex(secret), fromBase64(challenge.challenge));
  ws.send(JSON.stringify({type:'response', protocol:'nps/2', response:toBase64(proof)}));
  assert.deepEqual(JSON.parse(await nextText(ws)), {type:'denied'});
}

test('admin requires a provisioned owner and rejects malformed metadata', async () => {
  const key = 'synthetic-admin-token-'.repeat(2);
  const mf = makeRelay({ADMIN_KEY:key});
  try {
    const api = management(mf,key);
    assert.equal((await mf.dispatchFetch(ORIGIN+'/admin/devices')).status,401);
    assert.equal((await management(mf,'x'.repeat(key.length))('GET')).status,401);
    assert.equal((await mf.dispatchFetch(ORIGIN+'/internal/status')).status,404);
    assert.equal((await mf.dispatchFetch(ORIGIN+'/register/'+'b'.repeat(32),{method:'POST'})).status,403);
    for (const data of [{name:''}, {name:'Mac',key:'extra'}, {name:'a'.repeat(65)}]) {
      assert.equal((await api('POST','',data)).status,400);
    }
    const result = await api('GET');
    assert.equal(result.status,200);
    assert.deepEqual(result.body.devices,[]);
  } finally { await mf.dispose(); }
});

test('owner can rename, rotate and revoke without affecting another device', async () => {
  const token = 'owner-local-only-'.repeat(3);
  const mf = makeRelay({ADMIN_KEY:token});
  try {
    const api = management(mf, token);
    const {status,body:a} = await api('POST','',{name:' Mac '});
    assert.equal(status,201);
    assert.equal(a.name,'Mac');
    const {body:b} = await api('POST','',{name:'B'});
    const first = await credential(a);
    const second = await credential(b);
    const path = '/' + a.device_id;
    assert.equal((await api('PATCH',path,{name:'A'},a.revision)).status,204);
    const npc = await connect(mf, a.device_id,'npc');
    const mac = await connect(mf, a.device_id,'mac');
    const other = await connect(mf, b.device_id,'npc');
    await answerChallenge(npc, first);
    await answerChallenge(mac, first);
    await answerChallenge(other, second);
    const list = async () => {
      const res = await api('GET');
      assert.equal(res.status,200);
      for (const row of res.body.devices) {
        assert.deepEqual(Object.keys(row).sort(), ['created_ms','device_id','last_seen_ms','name','online','record_id','revision','revoked','sides']);
        assert.equal(row.online,row.sides.npc);
        if (row.online) assert.ok(row.last_seen_ms > 0 && row.last_seen_ms <= res.body.now_ms);
      }
      return res.body.devices;
    };
    const before = await list();
    assert.equal(before.length,2);
    assert.deepEqual(before.find(d=>d.device_id===a.device_id).sides,{npc:true,mac:true});
    const closed = Promise.all([onceClose(npc),onceClose(mac)]);
    const rotations = await Promise.all([api('POST',path+'/rotate',undefined,2),api('POST',path+'/rotate',undefined,2)]);
    assert.deepEqual(rotations.map(r=>r.status).sort(),[201,404]);
    const next = rotations.find(r=>r.status===201).body;
    for (const e of await withTimeout(closed,3000,'rotation')) assert.equal(e.code,4003);
    assert.notEqual(next.device_id,a.device_id);
    assert.equal(next.record_id,a.record_id);
    assert.equal(next.created_ms,a.created_ms);
    assert.equal(next.name,'A');
    await expectDenied(mf,a.device_id,first);
    await expectDenied(mf,next.device_id,first);
    const current = await credential(next);
    const reconnected = await connect(mf,next.device_id,'npc');
    await answerChallenge(reconnected,current);
    const gone = onceClose(reconnected);
    assert.equal((await api('DELETE','/'+next.device_id,undefined,next.revision)).status,204);
    assert.equal((await withTimeout(gone,3000,'revoke')).code,4003);
    await expectDenied(mf,next.device_id,current);
    const remaining = await list();
    assert.equal(remaining.length,1);
    assert.equal(remaining[0].device_id,b.device_id);
    assert.equal(remaining[0].online,true);
    other.close();
    await mf.unsafeEvictDurableObject('relay','DeviceIndex',{name:'owner',webSockets:'close'});
    const restored = await list();
    assert.deepEqual(restored.map(d=>d.record_id),[b.record_id]);
    assert.equal(restored[0].online,false);
    assert.ok(restored[0].last_seen_ms > 0);
    await expectDenied(mf,a.device_id,first);
  } finally { await mf.dispose(); }
});

test('concurrent enrollment respects the limit and removal releases one slot', async () => {
  const token = 'test-owner-capacity-'.repeat(2);
  const mf = makeRelay({ADMIN_KEY:token});
  try {
    const api = management(mf, token);
    const attempts = await Promise.all(Array.from({length:31}, (_, i) => api('POST','',{name:'local-' + i})));
    assert.equal(attempts.filter(r=>r.status===201).length,30);
    assert.equal(attempts.filter(r=>r.status===409).length,1);
    const result = await api('GET');
    assert.equal(result.status,200);
    const devices = result.body.devices;
    assert.equal(new Set(devices.map(d=>d.record_id)).size,30);
    assert.ok(devices.every(d=>!d.online && d.last_seen_ms===0));
    assert.equal((await api('DELETE','/'+devices[0].device_id,undefined,devices[0].revision)).status,204);
    assert.equal((await api('POST','',{name:'replacement'})).status,201);
    assert.equal((await api('POST','',{name:'x'.repeat(3000)})).status,400);
  } finally { await mf.dispose(); }
});

async function history(mf, token, base = '/admin/audit') {
  const res = await mf.dispatchFetch(ORIGIN + base, {headers:{Authorization:'Bearer ' + token}});
  assert.equal(res.status,200);
  assert.equal(res.headers.get('cache-control'),'no-store');
  return (await res.json()).events;
}

test('two editors cannot overwrite a newer name or act on a stale device', async () => {
  const token = 'two-editors-'.repeat(4);
  const mf = makeRelay({ADMIN_KEY:token});
  try {
    const left = management(mf,token);
    const right = management(mf,token);
    assert.equal((await mf.dispatchFetch(ORIGIN+'/admin/audit')).status,401);
    const {body:initial} = await left('POST','',{name:'private device name'});
    const path = '/' + initial.device_id;
    assert.equal(initial.revision,1);
    assert.equal((await right('PATCH',path,{name:'unversioned'})).status,428);
    const attempts = await Promise.all([
      left('PATCH',path,{name:'Left'},1),right('PATCH',path,{name:'Right'},1)
    ]);
    assert.deepEqual(attempts.map(x=>x.status).sort(),[204,412]);
    assert.equal((await right('POST',path+'/rotate',undefined,1)).status,412);
    assert.equal((await left('DELETE',path,undefined,1)).status,412);
    const saved = (await right('GET')).body.devices[0];
    assert.equal(saved.name,attempts[0].status===204 ? 'Left' : 'Right');
    assert.equal(saved.revision,2);
    assert.equal((await right('DELETE',path,undefined,2)).status,204);
    await mf.unsafeEvictDurableObject('relay','DeviceIndex',{name:'owner',webSockets:'close'});
    const events = await history(mf,token);
    assert.deepEqual(events.map(e=>[e.action,e.result]), [
      ['delete','success'],['delete','stale'],['rotate','stale'],['rename','stale'],
      ['rename','success'],['create','success']
    ]);
    for (const event of events) {
      assert.deepEqual(Object.keys(event).sort(),['action','actor','at_ms','record_id','result']);
      assert.equal(event.record_id,initial.record_id);
      assert.equal(event.actor,'owner');
    }
    assert.ok(!JSON.stringify(events).includes(initial.key));
    assert.ok(!JSON.stringify(events).includes('private device name'));
  } finally { await mf.dispose(); }
});

test('the owner history keeps the most recent 50 changes', async () => {
  const token = 'history-limit-'.repeat(3);
  const mf = makeRelay({ADMIN_KEY:token});
  try {
    const api = management(mf,token);
    const {body:first} = await api('POST','',{name:'first'});
    for (let i=1; i<=50; i++) {
      assert.equal((await api('PATCH','/'+first.device_id,{name:'edit '+i},i)).status,204);
    }
    const events = await history(mf,token);
    assert.equal(events.length,50);
    assert.ok(events.every(e => e.action==='rename'));
  } finally { await mf.dispose(); }
});

test('a failed room acknowledgement leaves a disabled, auditable device until retry', async () => {
  // Substitute only the room. The index, storage and management API remain real.
  const room = `
    import {DurableObject} from 'cloudflare:workers';
    export class RelayRoom extends DurableObject {
      async fetch(req) {
        if (new URL(req.url).pathname === '/internal/status')
          return Response.json({sides:{npc:true,mac:true},last_seen_ms:100});
        if (!await this.ctx.storage.get('attempted')) {
          await this.ctx.storage.put('attempted',true);
          return new Response(null,{status:503});
        }
        return new Response(null,{status:204});
      }
    }`;
  const token = 'test-close-failure-'.repeat(2);
  const mf = makeRelay({ADMIN_KEY:token}, undefined, room);
  try {
    const api = management(mf, token);
    const {body:a} = await api('POST','',{name:'test'});
    const path = '/' + a.device_id;
    assert.equal((await api('DELETE',path,undefined,1)).status,503);
    const [disabled] = (await api('GET')).body.devices;
    assert.equal(disabled.revoked,true);
    assert.deepEqual(disabled.sides,{npc:false,mac:false});
    assert.equal( disabled.revision,2);
    assert.equal((await api('DELETE',path,undefined,2)).status,204);
    assert.deepEqual((await history(mf,token)).map(e=>e.result),['success','disabled','success']);
    assert.deepEqual((await api('GET')).body.devices,[]);
  } finally { await mf.dispose(); }
});

test('management answers 401 unauthorized for wrong bearer credentials', async () => {
  const token = 'wrong-bearer-'.repeat(3);
  const mf = makeRelay({ADMIN_KEY:token});
  try {
    for (const wrong of [token.slice(0, -2) + 'zz', 'short', '']) {
      const res = await mf.dispatchFetch(ORIGIN + '/admin/devices', {headers:{Authorization:'Bearer ' + wrong}});
      assert.equal(res.status, 401);
      assert.equal(res.headers.get('cache-control'), 'no-store');
      assert.deepEqual(await res.json(), {error:'unauthorized'});
    }
    const missing = await mf.dispatchFetch(ORIGIN + '/admin/devices');
    assert.equal(missing.status, 401);
    assert.deepEqual(await missing.json(), {error:'unauthorized'});
    assert.equal((await management(mf, token)('GET')).status, 200);
  } finally { await mf.dispose(); }
});

test('managed mode refuses a well-formed legacy registration with 403', async () => {
  const token = 'legacy-register-'.repeat(3);
  const mf = makeRelay({ADMIN_KEY:token});
  try {
    const material = await syntheticDevice();
    const res = await mf.dispatchFetch(ORIGIN + '/register/' + material.device_id,
      {method:'POST', body: JSON.stringify({fingerprint: material.fingerprint})});
    assert.equal(res.status, 403);
    assert.equal(await res.text(), '');
  } finally { await mf.dispose(); }
});

test('the 31st enrollment answers 409 limit_reached', async () => {
  const token = 'capacity-error-'.repeat(3);
  const mf = makeRelay({ADMIN_KEY:token});
  try {
    const api = management(mf, token);
    for (let i = 0; i < 30; i++) assert.equal((await api('POST', '', {name:'cap-' + i})).status, 201);
    const overflow = await api('POST', '', {name:'overflow'});
    assert.equal(overflow.status, 409);
    assert.deepEqual(overflow.body, {error:'limit_reached'});
    assert.equal((await api('GET')).body.devices.length, 30);
  } finally { await mf.dispose(); }
});

test('renaming a revoked device answers 409 revoked', async () => {
  // Substitute only the room: the revoke acknowledgement never succeeds, so
  // the index keeps a disabled record that a rename must refuse.
  const room = `
    import {DurableObject} from 'cloudflare:workers';
    export class RelayRoom extends DurableObject {
      async fetch(req) {
        if (new URL(req.url).pathname === '/internal/status')
          return Response.json({sides:{npc:true,mac:true},last_seen_ms:100});
        return new Response(null,{status:503});
      }
    }`;
  const token = 'revoked-rename-'.repeat(3);
  const mf = makeRelay({ADMIN_KEY:token}, undefined, room);
  try {
    const api = management(mf, token);
    const {body:a} = await api('POST', '', {name:'to disable'});
    const path = '/' + a.device_id;
    assert.equal((await api('DELETE', path, undefined, 1)).status, 503);
    const [disabled] = (await api('GET')).body.devices;
    assert.equal(disabled.revoked, true);
    const denied = await api('PATCH', path, {name:'retry name'}, 2);
    assert.equal(denied.status, 409);
    assert.deepEqual(denied.body, {error:'revoked'});
  } finally { await mf.dispose(); }
});

test('reserved route prefixes reject case variants while /admin stays exact', async () => {
  const token = 'case-prefix-'.repeat(3);
  const mf = makeRelay({ADMIN_KEY:token});
  try {
    const id = 'c'.repeat(32);
    for (const [method, path] of [
      ['GET', '/Admin/devices'],
      ['GET', '/ADMIN/audit'],
      ['POST', '/Register/' + id],
      ['GET', '/Relay/' + id + '/npc'],
      ['GET', '/Internal/status'],
    ]) {
      const res = await mf.dispatchFetch(ORIGIN + path, {method, headers:{Authorization:'Bearer ' + token}});
      assert.equal(res.status, 404, method + ' ' + path);
      assert.equal(await res.text(), 'not found');
    }
    assert.equal((await management(mf, token)('GET')).status, 200);
  } finally { await mf.dispose(); }
});

test('default route families stay at /admin and /relay', async () => {
  const token = 'default-families-'.repeat(2);
  const mf = makeRelay({ADMIN_KEY:token});
  try {
    assert.equal((await management(mf, token)('GET')).status, 200);
    assert.deepEqual(await history(mf, token), []);
    // Managed mode: legacy fingerprint registration is closed with 403, so a
    // device joins through the management API and connects at the default
    // relay prefix.
    const material = await syntheticDevice();
    const legacy = await mf.dispatchFetch(`${ORIGIN}/register/${material.device_id}`,
      {method: 'POST', body: JSON.stringify({fingerprint: material.fingerprint})});
    assert.equal(legacy.status, 403);
    const {body} = await management(mf, token)('POST', '', {name:'default relay device'});
    await answerChallenge(await connect(mf, body.device_id, 'npc'), await credential(body));
  } finally { await mf.dispose(); }
});

test('a custom ADMIN_PATH serves the management family end to end', async () => {
  const token = 'custom-admin-path-'.repeat(2);
  const mf = makeRelay({ADMIN_KEY:token, ADMIN_PATH:'/owner-console'});
  try {
    const api = management(mf, token, '/owner-console/devices');
    assert.equal((await api('GET')).status, 200);
    assert.deepEqual(await history(mf, token, '/owner-console/audit'), []);
    const {status, body} = await api('POST', '', {name:'console device'});
    assert.equal(status, 201);
    assert.equal(body.name, 'console device');
    assert.equal((await api('PATCH', '/' + body.device_id, {name:'renamed'}, 1)).status, 204);
    assert.deepEqual((await history(mf, token, '/owner-console/audit')).map(e => [e.action, e.result]),
      [['rename', 'success'], ['create', 'success']]);
    // The managed device still connects through the default relay prefix.
    await answerChallenge(await connect(mf, body.device_id, 'npc'), await credential(body));
  } finally { await mf.dispose(); }
});

test('the legacy /admin family answers 404 once ADMIN_PATH is set', async () => {
  const token = 'legacy-admin-404-'.repeat(2);
  const mf = makeRelay({ADMIN_KEY:token, ADMIN_PATH:'/owner-console'});
  try {
    for (const path of ['/admin/devices', '/admin/audit']) {
      const res = await mf.dispatchFetch(ORIGIN + path, {headers:{Authorization:'Bearer ' + token}});
      assert.equal(res.status, 404, path);
      assert.equal(await res.text(), 'not found');
    }
    assert.equal((await management(mf, token, '/owner-console/devices')('GET')).status, 200);
  } finally { await mf.dispose(); }
});

test('a custom RELAY_PATH carries both websocket sides', async () => {
  const openAt = async (mf, path) => {
    const response = await mf.dispatchFetch(ORIGIN + path, {headers:{Upgrade:'websocket'}});
    assert.equal(response.status, 101);
    const ws = response.webSocket;
    ws.accept();
    channelFor(ws);
    return ws;
  };
  const legacy = makeRelay({RELAY_PATH:'/tunnel'});
  try {
    const material = await syntheticDevice();
    await register(legacy, material);
    const npc = await openAt(legacy, `/tunnel/${material.device_id}/npc`);
    const mac = await openAt(legacy, `/tunnel/${material.device_id}/mac`);
    await answerChallenge(npc, material.fingerprint);
    await answerChallenge(mac, material.fingerprint);
    mac.send(encodeFrame(8, FLAGS.OPEN));
    assert.equal((await nextFrame(npc)).flags, FLAGS.OPEN);
    npc.send(encodeFrame(8, FLAGS.DATA, new Uint8Array([42])));
    assert.deepEqual((await nextFrame(mac)).payload, new Uint8Array([42]));
    // A plain GET without an upgrade header keeps the strict 404.
    assert.equal((await legacy.dispatchFetch(ORIGIN + `/tunnel/${material.device_id}/npc`)).status, 404);
  } finally { await legacy.dispose(); }
  const token = 'managed-tunnel-'.repeat(3);
  const managed = makeRelay({ADMIN_KEY:token, RELAY_PATH:'/tunnel'});
  try {
    const {body} = await management(managed, token)('POST', '', {name:'tunnel device'});
    await answerChallenge(await openAt(managed, `/tunnel/${body.device_id}/npc`), await credential(body));
  } finally { await managed.dispose(); }
});

test('the legacy /relay family answers 404 once RELAY_PATH is set', async () => {
  const mf = makeRelay({RELAY_PATH:'/tunnel'});
  try {
    const hex = 'd'.repeat(32);
    const upgraded = await mf.dispatchFetch(ORIGIN + `/relay/${hex}/npc`, {headers:{Upgrade:'websocket'}});
    assert.equal(upgraded.status, 404);
    assert.equal(await upgraded.text(), 'not found');
    assert.equal((await mf.dispatchFetch(ORIGIN + `/relay/${hex}`)).status, 404);
    assert.equal((await mf.dispatchFetch(ORIGIN + '/tunnel/leftover')).status, 404);
  } finally { await mf.dispose(); }
});

test('a malformed prefix fails its family closed with 503', async () => {
  const token = 'format-invalid-prefix-'.repeat(2);
  const closed = makeRelay({ADMIN_KEY:token, ADMIN_PATH:'/console/'});
  try {
    for (const path of ['/admin/devices', '/admin/audit', '/console/devices']) {
      const res = await closed.dispatchFetch(ORIGIN + path, {headers:{Authorization:'Bearer ' + token}});
      assert.equal(res.status, 503, path);
      assert.equal(res.headers.get('cache-control'), 'no-store');
      assert.deepEqual(await res.json(), {error:'unavailable'});
    }
  } finally { await closed.dispose(); }
  const relay = makeRelay({RELAY_PATH:'/tunnel/'});
  try {
    const hex = 'e'.repeat(32);
    for (const path of [`/relay/${hex}/npc`, `/tunnel/${hex}/npc`]) {
      const res = await relay.dispatchFetch(ORIGIN + path, {headers:{Upgrade:'websocket'}});
      assert.equal(res.status, 503, path);
      assert.deepEqual(await res.json(), {error:'unavailable'});
    }
  } finally { await relay.dispose(); }
});

test('conflicting prefixes fail their families closed', async () => {
  const token = 'conflicting-'.repeat(3);
  const same = makeRelay({ADMIN_KEY:token, ADMIN_PATH:'/gate', RELAY_PATH:'/gate'});
  try {
    const hex = 'f'.repeat(32);
    for (const [path, headers] of [
      ['/gate/devices', {Authorization:'Bearer ' + token}],
      ['/admin/devices', {Authorization:'Bearer ' + token}],
      [`/gate/${hex}/npc`, {Upgrade:'websocket'}],
      [`/relay/${hex}/npc`, {Upgrade:'websocket'}],
    ]) {
      const res = await same.dispatchFetch(ORIGIN + path, {method:'GET', headers});
      assert.equal(res.status, 503, path);
      assert.deepEqual(await res.json(), {error:'unavailable'});
    }
  } finally { await same.dispose(); }
  // A custom path colliding with the other family's default closes only its own family.
  const clash = makeRelay({ADMIN_PATH:'/relay'});
  try {
    assert.equal((await clash.dispatchFetch(ORIGIN + '/admin/devices')).status, 503);
    const material = await syntheticDevice();
    await register(clash, material);
    await answerChallenge(await connect(clash, material.device_id, 'npc'), material.fingerprint);
  } finally { await clash.dispose(); }
});

test('prefix boundaries do not absorb neighboring paths', async () => {
  const token = 'prefix-boundary-'.repeat(2);
  const mf = makeRelay({ADMIN_KEY:token, ADMIN_PATH:'/adminpath', RELAY_PATH:'/link'});
  try {
    assert.equal((await management(mf, token, '/adminpath/devices')('GET')).status, 200);
    for (const path of ['/adminpathx/devices', '/ADMINPATH/devices', `/linkx/${'a'.repeat(32)}/npc`]) {
      const res = await mf.dispatchFetch(ORIGIN + path);
      assert.equal(res.status, 200, path);
      assert.match(res.headers.get('content-type') || '', /text\/html/);
    }
    assert.equal((await mf.dispatchFetch(ORIGIN + '/adminpath/' + 'b'.repeat(32))).status, 404);
  } finally { await mf.dispose(); }
});

test('OPEN payload travels byte for byte and a legacy empty OPEN passes', async () => {
  const mf = makeRelay();
  try {
    const material = await syntheticDevice();
    const {npc, mac} = await pair(mf, material);
    const bytes = text => new TextEncoder().encode(text);
    // Both host forms reach the npc unchanged: dotted IPv4 and bracketed IPv6.
    for (const [streamID, target] of [[21, '127.0.0.1:9090'], [22, '[::1]:443']]) {
      mac.send(encodeFrame(streamID, FLAGS.OPEN, bytes(target)));
      const opened = await nextFrame(npc, true);
      assert.equal(opened.flags, FLAGS.OPEN);
      assert.equal(opened.streamID, streamID);
      assert.deepEqual(opened.payload, bytes(target));
      assert.equal(new TextDecoder().decode(opened.payload), target);
    }
    // A legacy OPEN without a payload keeps flowing through.
    mac.send(encodeFrame(23, FLAGS.OPEN));
    const legacy = await nextFrame(npc, true);
    assert.equal(legacy.flags, FLAGS.OPEN);
    assert.equal(legacy.streamID, 23);
    assert.equal(legacy.payload.length, 0);
    // DATA, CLOSE and RESET payloads pass through unchanged in both directions.
    const target = bytes('host.example:443');
    mac.send(encodeFrame(21, FLAGS.DATA, target));
    const data = await nextFrame(npc, true);
    assert.equal(data.flags, FLAGS.DATA);
    assert.deepEqual(data.payload, target);
    mac.send(encodeFrame(21, FLAGS.CLOSE, target));
    const closed = await nextFrame(npc, true);
    assert.equal(closed.flags, FLAGS.CLOSE);
    assert.deepEqual(closed.payload, target);
    mac.send(encodeFrame(24, FLAGS.OPEN, target));
    assert.equal((await nextFrame(npc, true)).flags, FLAGS.OPEN);
    npc.send(encodeFrame(24, FLAGS.RESET, target));
    const reset = await nextFrame(mac, true);
    assert.equal(reset.flags, FLAGS.RESET);
    assert.equal(reset.streamID, 24);
    assert.deepEqual(reset.payload, target);
  } finally { await mf.dispose(); }
});

// Two authorized macs may share one room with a single npc (R13C). The macs
// handshake independently; stream numbers are per mac, remapped to unique
// global ids toward the npc and restored to the local number on the way back.
async function trio(mf, material) {
  await register(mf, material);
  const npc = await connect(mf, material.device_id, 'npc');
  const mac1 = await connect(mf, material.device_id, 'mac');
  const mac2 = await connect(mf, material.device_id, 'mac');
  await answerChallenge(npc, material.fingerprint);
  const welcome1 = await answerChallenge(mac1, material.fingerprint);
  const welcome2 = await answerChallenge(mac2, material.fingerprint);
  return {npc, mac1, mac2, welcome1, welcome2};
}

// Assert a socket stays quiet for a while: no frame, text or close event.
async function assertSilent(ws, ms, label) {
  // A timed-out read would leave a waiter that consumes the next real reply.
  const next = channelFor(ws);
  await sleep(ms);
  assert.equal(next.pending(), 0, label);
  assert.equal(ws.readyState, 1, label);
}

// Both macs open the same local stream id; data markers reveal which global
// id belongs to which mac without assuming any delivery order.
async function openPairedStreams(npc, mac1, mac2, localID) {
  mac1.send(encodeFrame(localID, FLAGS.OPEN));
  mac2.send(encodeFrame(localID, FLAGS.OPEN));
  const opens = [await nextFrame(npc, true), await nextFrame(npc, true)];
  for (const open of opens) assert.equal(open.flags, FLAGS.OPEN);
  assert.notEqual(opens[0].streamID, opens[1].streamID, 'global stream ids must differ');
  mac1.send(encodeFrame(localID, FLAGS.DATA, new Uint8Array([1, 1])));
  mac2.send(encodeFrame(localID, FLAGS.DATA, new Uint8Array([2, 2])));
  const dataFrames = [await nextFrame(npc, true), await nextFrame(npc, true)];
  for (const frame of dataFrames) assert.equal(frame.flags, FLAGS.DATA);
  const fromMac1 = dataFrames.find(frame => frame.payload[0] === 1);
  const fromMac2 = dataFrames.find(frame => frame.payload[0] === 2);
  assert.ok(fromMac1 && fromMac2, 'both macs deliver data to the npc');
  const globals = new Set(opens.map(frame => frame.streamID));
  assert.ok(globals.has(fromMac1.streamID) && globals.has(fromMac2.streamID), 'data travels under global ids');
  assert.notEqual(fromMac1.streamID, fromMac2.streamID);
  return {mac1Global: fromMac1.streamID, mac2Global: fromMac2.streamID};
}

test('two macs authenticate before the first OPEN and keep isolated streams', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 60000, RELAY_IDLE_MS: 30000});
  try {
    const material = await syntheticDevice();
    const {npc, mac1, mac2, welcome1, welcome2} = await trio(mf, material);
    // Independent handshakes; both welcome fields stay present.
    for (const welcome of [welcome1, welcome2]) {
      assert.equal(welcome.role, 'mac');
      assert.equal(welcome.npcOnline, true);
      assert.ok(Number.isInteger(welcome.firstStreamID) && welcome.firstStreamID >= 1);
    }
    const {mac1Global, mac2Global} = await openPairedStreams(npc, mac1, mac2, 7);

    // Npc replies reach only the owning mac, with the local number restored.
    npc.send(encodeFrame(mac1Global, FLAGS.DATA, new Uint8Array([9, 9])));
    const toMac1 = await nextFrame(mac1, true);
    assert.equal(toMac1.flags, FLAGS.DATA);
    assert.equal(toMac1.streamID, 7);
    assert.deepEqual(toMac1.payload, new Uint8Array([9, 9]));
    await assertSilent(mac2, 200, 'mac2 must not see mac1 data');

    npc.send(encodeFrame(mac2Global, FLAGS.ACK));
    const ackToMac2 = await nextFrame(mac2, true);
    assert.equal(ackToMac2.flags, FLAGS.ACK);
    assert.equal(ackToMac2.streamID, 7);
    await assertSilent(mac1, 200, 'mac1 must not see mac2 ack');

    // Mac frames travel under the npc-side global ids.
    mac1.send(encodeFrame(7, FLAGS.ACK));
    const ackFromMac1 = await nextFrame(npc, true);
    assert.equal(ackFromMac1.flags, FLAGS.ACK);
    assert.equal(ackFromMac1.streamID, mac1Global);
    mac2.send(encodeFrame(7, FLAGS.CLOSE));
    const closed = await nextFrame(npc, true);
    assert.equal(closed.flags, FLAGS.CLOSE);
    assert.equal(closed.streamID, mac2Global);

    // Resetting one mac only resets that mac, with the local id restored.
    npc.send(encodeFrame(mac1Global, FLAGS.RESET));
    const resetToMac1 = await nextFrame(mac1, true);
    assert.equal(resetToMac1.flags, FLAGS.RESET);
    assert.equal(resetToMac1.streamID, 7);
    await assertSilent(mac2, 200, 'reset must not leak to mac2');
  } finally { await mf.dispose(); }
});

test('one mac leaving or returning never disturbs the other mac or the npc', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 60000, RELAY_IDLE_MS: 30000});
  try {
    const material = await syntheticDevice();
    const {npc, mac1, mac2} = await trio(mf, material);
    const {mac1Global, mac2Global} = await openPairedStreams(npc, mac1, mac2, 7);

    // mac1 departs: only its own stream is reset on the npc side.
    mac1.close();
    const reset = await nextFrame(npc, true);
    assert.equal(reset.flags, FLAGS.RESET);
    assert.equal(reset.streamID, mac1Global);
    await assertSilent(mac2, 250, 'mac1 departure must not touch mac2');

    // mac2 and the npc keep working on the surviving stream.
    mac2.send(encodeFrame(7, FLAGS.DATA, new Uint8Array([5, 5])));
    const still = await nextFrame(npc, true);
    assert.equal(still.flags, FLAGS.DATA);
    assert.equal(still.streamID, mac2Global);
    npc.send(encodeFrame(mac2Global, FLAGS.DATA, new Uint8Array([6, 6])));
    const back = await nextFrame(mac2, true);
    assert.equal(back.flags, FLAGS.DATA);
    assert.equal(back.streamID, 7);
    assert.deepEqual(back.payload, new Uint8Array([6, 6]));
    npc.send(encodeFrame(0, FLAGS.HEARTBEAT));
    assert.equal((await nextFrame(npc)).flags, FLAGS.HEARTBEAT);

    // mac1 returns: fresh handshake, a fresh global id, no reuse.
    const mac1b = await connect(mf, material.device_id, 'mac');
    const welcome = await answerChallenge(mac1b, material.fingerprint);
    assert.equal(welcome.npcOnline, true);
    mac1b.send(encodeFrame(welcome.firstStreamID, FLAGS.OPEN));
    const reopened = await nextFrame(npc, true);
    assert.equal(reopened.flags, FLAGS.OPEN);
    const freshGlobal = reopened.streamID;
    assert.ok(freshGlobal !== mac1Global && freshGlobal !== mac2Global, 'global ids must not repeat');

    // A late response for the departed mac1 stream is refused for the sender
    // and never delivered to the other sockets.
    npc.send(encodeFrame(mac1Global, FLAGS.DATA, new Uint8Array([7, 7])));
    const refused = await nextFrame(npc, true);
    assert.equal(refused.flags, FLAGS.RESET);
    assert.equal(refused.streamID, mac1Global);
    await assertSilent(mac2, 250, 'late frames must not leak to mac2');
    await assertSilent(mac1b, 250, 'late frames must not leak to the returning mac1');

    // The returning mac1 works on its fresh stream in both directions.
    mac1b.send(encodeFrame(welcome.firstStreamID, FLAGS.DATA, new Uint8Array([8, 8])));
    const fresh = await nextFrame(npc, true);
    assert.equal(fresh.flags, FLAGS.DATA);
    assert.equal(fresh.streamID, freshGlobal);
    npc.send(encodeFrame(freshGlobal, FLAGS.DATA, new Uint8Array([4, 4])));
    const back1b = await nextFrame(mac1b, true);
    assert.equal(back1b.flags, FLAGS.DATA);
    assert.equal(back1b.streamID, welcome.firstStreamID);
    assert.deepEqual(back1b.payload, new Uint8Array([4, 4]));
    await assertSilent(mac2, 200, 'returning mac data must not leak to mac2');
  } finally { await mf.dispose(); }
});

test('managed rotation closes the npc and both macs together', async () => {
  const token = 'two-mac-rotation-'.repeat(3);
  const mf = makeRelay({ADMIN_KEY: token});
  try {
    const api = management(mf, token);
    const {body: device} = await api('POST', '', {name: 'shared device'});
    const fingerprint = await credential(device);
    const npc = await connect(mf, device.device_id, 'npc');
    const mac1 = await connect(mf, device.device_id, 'mac');
    const mac2 = await connect(mf, device.device_id, 'mac');
    await answerChallenge(npc, fingerprint);
    const welcome1 = await answerChallenge(mac1, fingerprint);
    const welcome2 = await answerChallenge(mac2, fingerprint);
    assert.equal(welcome1.npcOnline, true);
    assert.equal(welcome2.npcOnline, true);
    mac1.send(encodeFrame(7, FLAGS.OPEN));
    assert.equal((await nextFrame(npc, true)).flags, FLAGS.OPEN);
    const closing = Promise.all([onceClose(npc), onceClose(mac1), onceClose(mac2)]);
    const {status, body: rotated} = await api('POST', '/' + device.device_id + '/rotate', undefined, 1);
    assert.equal(status, 201);
    assert.notEqual(rotated.device_id, device.device_id);
    assert.equal(rotated.record_id, device.record_id);
    for (const event of await withTimeout(closing, 3000, 'rotation closes all sides')) {
      assert.equal(event.code, 4003);
    }
  } finally { await mf.dispose(); }
});

test('one idle mac frees its slot while the second mac keeps its stream', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 100, RELAY_IDLE_MS: 500});
  try {
    const material = await syntheticDevice();
    const {npc, mac1, mac2} = await trio(mf, material);
    const {mac1Global, mac2Global} = await openPairedStreams(npc, mac1, mac2, 1);
    const keepAlive = setInterval(() => {
      for (const ws of [npc, mac2]) if (ws.readyState === 1) ws.send(encodeFrame(0, FLAGS.HEARTBEAT));
    }, 80);
    try {
      assert.equal((await withTimeout(onceClose(mac1), 3000, 'one idle mac')).code, 4000);
      const reset = await nextFrame(npc, true);
      assert.equal(reset.flags, FLAGS.RESET);
      assert.equal(reset.streamID, mac1Global);
      const replacement = await connect(mf, material.device_id, 'mac');
      await answerChallenge(replacement, material.fingerprint);
      npc.send(encodeFrame(mac2Global, FLAGS.DATA, new Uint8Array([42])));
      const reply = await nextFrame(mac2, true);
      assert.equal(reply.streamID, 1);
      assert.deepEqual([...reply.payload], [42]);
    } finally { clearInterval(keepAlive); }
  } finally { await mf.dispose(); }
});

test('a high local ID cannot exhaust the other mac and npc loss closes both', async () => {
  const mf = makeRelay({RELAY_HEARTBEAT_MS: 60000, RELAY_IDLE_MS: 30000});
  try {
    const {npc, mac1, mac2} = await trio(mf, await syntheticDevice());
    mac1.send(encodeFrame(0xffffffff, FLAGS.OPEN));
    const first = await nextFrame(npc);
    assert.equal(first.flags, FLAGS.OPEN);
    mac2.send(encodeFrame(1, FLAGS.OPEN));
    const second = await nextFrame(npc);
    assert.equal(second.flags, FLAGS.OPEN);
    assert.notEqual(first.streamID, second.streamID);
    const closed = Promise.all([onceClose(mac1), onceClose(mac2)]);
    npc.close();
    for (const [mac, id] of [[mac1, 0xffffffff], [mac2, 1]]) {
      const reset = await nextFrame(mac);
      assert.equal(reset.flags, FLAGS.RESET);
      assert.equal(reset.streamID, id);
    }
    for (const event of await withTimeout(closed, 3000, 'npc loss')) assert.equal(event.code, 1000);
  } finally { await mf.dispose(); }
});

test('only authenticated NPC ingress updates the optional owner network snapshot', async () => {
  const token = 'synthetic-device-owner-'.repeat(2);
  const mf = makeRelay({ADMIN_KEY:token, ADMIN_PATH:'/owner', RELAY_PATH:'/link'});
  const api = management(mf, token, '/owner/devices');
  try {
    const {body:device} = await api('POST', '', {name:'network test'});
    const secret = await credential(device);
    const list = async () => {
      const res = await mf.dispatchFetch(ORIGIN + '/owner/devices', {
        headers:{authorization:'Bearer ' + token, 'X-NPS-Device-Network':'1'}});
      assert.equal(res.status, 200);
      assert.equal(res.headers.get('cache-control'), 'no-store');
      return (await res.json()).devices[0];
    };
    const open = async (role, ip, cf = {}) => {
      const res = await mf.dispatchFetch(ORIGIN + '/link/' + device.device_id + '/' + role, {
        cf, headers:{Upgrade:'websocket','CF-Connecting-IP':ip,
          'X-NPS-Edge-Network':encodeURIComponent('{"ip":"192.0.2.19"}'), 'X-Forwarded-For':'192.0.2.18'}
      });
      assert.equal(res.status, 101);
      res.webSocket.accept();
      channelFor(res.webSocket);
      return res.webSocket;
    };
    const anon = await mf.dispatchFetch(ORIGIN+'/owner/devices',{headers:{'X-NPS-Device-Network':'1'}});
    assert.equal(anon.status,401);
    const address = '203.0.113.25';
    const npc = await open('npc', address, {country:'AU',region:'Western Australia',city:'Perth',
      asOrganization:'Example Network',asn:64496,latitude:'-31.9'});
    assert.equal((await list()).npc_network,undefined);
    await answerChallenge(npc, secret);
    const first = {ip:address,country:'AU',region:'Western Australia',city:'Perth',
      organization:'Example Network',asn:64496};
    assert.deepEqual((await list()).npc_network,first);
    assert.equal('npc_network' in (await api('GET')).body.devices[0],false);
    for (const ip of ['192.0.2.1','192.0.2.2']) {
      const mac = await open('mac', ip);
      const welcome = await answerChallenge(mac,secret);
      assert.equal(welcome.npc_network,undefined);
    }
    assert.deepEqual((await list()).npc_network,first);
    npc.close();
    for (let i = 0; i < 40 && (await list()).online; i++) await sleep(20);
    await mf.unsafeEvictDurableObject('relay','RelayRoom',{name:'managed:' + device.device_id,webSockets:'close'});
    const offline = await list();
    assert.equal(offline.online,false);
    assert.deepEqual(offline.npc_network,first);
    const denied = await open('npc','192.0.2.33');
    await nextText(denied);
    denied.send(JSON.stringify({type:'response',protocol:'nps/2',response:'AAAA'}));
    assert.equal(JSON.parse(await nextText(denied)).type,'denied');
    assert.deepEqual((await list()).npc_network,first);
    const next = await open('npc','2001:db8::1',{country:'JP',region:null,city:null,asn:null,asOrganization:null});
    await answerChallenge(next,secret);
    assert.deepEqual((await list()).npc_network,{ip:'2001:db8::1',country:'JP'});
    const rotated = await api('POST','/' + device.device_id + '/rotate',undefined,device.revision);
    assert.equal(rotated.status,201);
    assert.equal((await list()).npc_network,undefined);
    assert.equal((await api('DELETE','/'+rotated.body.device_id,undefined,rotated.body.revision)).status,204);
    assert.equal(await list(),undefined);
  } finally { await mf.dispose(); }
});

test('network metadata handles missing fields, international names and pseudo IPv4', () => {
  const synthetic = (headers, cf) => ({headers:new Headers(headers),cf});
  const client = new Request(ORIGIN, {headers:{'X-NPS-Edge-Network':'spoofed'}});
  for (const ip of ['', 'host.test', '300.0.0.1', '::1::1', '203.0.113.5, 203.0.113.7']) {
    const original = synthetic({'CF-Connecting-IP':ip});
    assert.equal(roomNetwork(withIngressNetwork(client,original)),null);
  }
  const edge = synthetic({'CF-Connecting-IP':'240.1.2.3','CF-Connecting-IPv6':'2001:db8::7'},
    {country:'DE',city:'München',region:'Bayern',asOrganization:'示例网络',asn:64512});
  assert.deepEqual(roomNetwork(withIngressNetwork(client,edge)),
    {ip:'2001:db8::7',country:'DE',city:'München',region:'Bayern',organization:'示例网络',asn:64512});
  assert.equal(ingressNetwork(synthetic({'CF-Connecting-IP':'240.1.2.3'})),null);
  const partial = synthetic({'CF-Connecting-IP':'203.0.113.4','CF-Connecting-IPv6':'2001:db8::3'},
    {country:'XX',city:'bad\nvalue',region:'r'.repeat(129),asn:-1,asOrganization:'x'.repeat(257)});
  assert.deepEqual(roomNetwork(withIngressNetwork(client,partial)),{ip:'203.0.113.4'});
});
