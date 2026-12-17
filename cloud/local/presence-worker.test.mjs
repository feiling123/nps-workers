// presence-worker tests. node:test drives the worker's real fetch, observe
// and list code against an in-memory node:sqlite database that mirrors the D1
// prepare/bind/run/first/all surface, so every UPSERT and SELECT runs as real
// SQL on the STRICT presence table defined in monitor-server.mjs. No network
// and no dependencies beyond the Node standard library.
import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import worker from './presence-worker.mjs';

const SCHEMA =
  'CREATE TABLE IF NOT EXISTS presence(device_id TEXT PRIMARY KEY,platform TEXT NOT NULL,' +
  'architecture TEXT NOT NULL,last_seen_ms INTEGER NOT NULL,samples INTEGER NOT NULL) STRICT';
// A corrupted-state shape: without the primary key duplicate ids can exist.
const LOOSE_SCHEMA =
  'CREATE TABLE IF NOT EXISTS presence(device_id TEXT,platform TEXT,architecture TEXT,' +
  'last_seen_ms INTEGER,samples INTEGER) STRICT';
const BASE = 'https://local.invalid';
const INSERT =
  'INSERT INTO presence(device_id,platform,architecture,last_seen_ms,samples) VALUES (?,?,?,?,?)';
const id = (n) => n.toString(16).padStart(32, '0');

// Minimal D1 stand-in: prepare returns a statement, bind fixes the parameters,
// and run/first/all answer with the result shapes the worker expects.
function makeEnv(schema = SCHEMA) {
  const db = new DatabaseSync(':memory:');
  db.exec(schema);
  const api = (stmt, args) => ({
    run: async () => { stmt.run(...args); return {success: true}; },
    first: async () => stmt.get(...args) ?? null,
    all: async () => ({results: stmt.all(...args)}),
  });
  return {DB: {prepare(sql) {
    const stmt = db.prepare(sql);
    return {bind: (...args) => api(stmt, args), ...api(stmt, [])};
  }}};
}

const observe = (env, body) => worker.fetch(
  new Request(BASE + '/observe', {method: 'POST', body: JSON.stringify(body)}), env);
const postRaw = (env, body) => worker.fetch(
  new Request(BASE + '/observe', {method: 'POST', body}), env);
const list = (env) => worker.fetch(new Request(BASE + '/list'), env);
const insert = (env, deviceId, ts, samples = 1, platform = 'darwin', architecture = 'arm64') =>
  env.DB.prepare(INSERT).bind(deviceId, platform, architecture, ts, samples).run();
const rowCount = async (env) =>
  (await env.DB.prepare('SELECT COUNT(*) AS count FROM presence').first()).count;

test('GET /list answers 200 with an empty registry', async () => {
  const env = makeEnv();
  const res = await list(env);
  assert.equal(res.status, 200);
  const data = await res.json();
  assert.equal(typeof data.now_ms, 'number');
  assert.deepEqual(data.devices, []);
});

test('POST /observe registers a new device', async () => {
  const env = makeEnv();
  const deviceId = id(1);
  const res = await observe(env, {device_id: deviceId, platform: 'linux', architecture: 'amd64'});
  assert.equal(res.status, 204);
  const row = await env.DB.prepare(
    'SELECT platform,architecture,last_seen_ms,samples FROM presence WHERE device_id=?')
    .bind(deviceId).first();
  assert.ok(Number.isSafeInteger(row.last_seen_ms) && row.last_seen_ms > 0 && row.last_seen_ms <= Date.now());
  const data = await (await list(env)).json();
  assert.deepEqual(data.devices, [
    {device_id: deviceId, platform: 'linux', architecture: 'amd64',
     last_seen_ms: row.last_seen_ms, samples: 1, online: true}]);
});

test('POST /observe refreshes an existing device', async () => {
  const env = makeEnv();
  const deviceId = id(2);
  const body = {device_id: deviceId, platform: 'darwin', architecture: 'arm64'};
  assert.equal((await observe(env, body)).status, 204);
  const before = await env.DB.prepare(
    'SELECT last_seen_ms FROM presence WHERE device_id=?').bind(deviceId).first();
  assert.equal((await observe(env, body)).status, 204);
  const row = await env.DB.prepare(
    'SELECT last_seen_ms,samples FROM presence WHERE device_id=?').bind(deviceId).first();
  assert.equal(row.samples, 2);
  assert.ok(row.last_seen_ms >= before.last_seen_ms);
  const data = await (await list(env)).json();
  assert.equal(data.devices.length, 1);
  assert.equal(data.devices[0].samples, 2);
  assert.equal(data.devices[0].online, true);
});

test('POST /observe answers 409 on platform or architecture conflicts', async () => {
  const env = makeEnv();
  const deviceId = id(3);
  await observe(env, {device_id: deviceId, platform: 'darwin', architecture: 'arm64'});
  for (const body of [
    {device_id: deviceId, platform: 'linux', architecture: 'arm64'},
    {device_id: deviceId, platform: 'darwin', architecture: 'amd64'},
  ]) {
    const res = await observe(env, body);
    assert.equal(res.status, 409);
    assert.deepEqual(await res.json(), {error: 'device_conflict'});
  }
  // Rejected attempts leave the stored row untouched.
  const row = await env.DB.prepare(
    'SELECT platform,architecture,samples FROM presence WHERE device_id=?').bind(deviceId).first();
  assert.deepEqual({...row}, {platform: 'darwin', architecture: 'arm64', samples: 1});
});

test('POST /observe enforces the 30 device ceiling', async () => {
  const env = makeEnv();
  for (let i = 0; i < 30; i++) await insert(env, id(i), Date.now());
  const res = await observe(env, {device_id: id(99), platform: 'linux', architecture: 'amd64'});
  assert.equal(res.status, 409);
  assert.deepEqual(await res.json(), {error: 'registry_full'});
  assert.equal(await rowCount(env), 30);
  // Existing devices still refresh at capacity.
  assert.equal((await observe(env, {device_id: id(7), platform: 'darwin', architecture: 'arm64'})).status, 204);
  const data = await (await list(env)).json();
  assert.equal(data.devices.length, 30);
  assert.ok(data.devices.every((d) => d.online));
});

test('GET /list answers 503 when more than 30 rows exist', async () => {
  const env = makeEnv();
  for (let i = 0; i < 31; i++) await insert(env, id(i), Date.now());
  const res = await list(env);
  assert.equal(res.status, 503);
  assert.deepEqual(await res.json(), {error: 'data_unavailable'});
});

test('GET /list orders devices by device_id', async () => {
  const env = makeEnv();
  const ids = [id(10), id(2), id(255), id(0)];
  for (const deviceId of ids) await insert(env, deviceId, Date.now());
  const data = await (await list(env)).json();
  assert.deepEqual(data.devices.map((d) => d.device_id), [...ids].sort());
});

test('GET /list marks the 15 second online boundary', async () => {
  const env = makeEnv();
  const fixed = 1735689600000;
  await insert(env, id(1), fixed);
  await insert(env, id(2), fixed - 14999);
  await insert(env, id(3), fixed - 15000);
  await insert(env, id(4), fixed - 15001);
  const realNow = Date.now;
  Date.now = () => fixed;
  try {
    const res = await list(env);
    assert.equal(res.status, 200);
    const data = await res.json();
    assert.equal(data.now_ms, fixed);
    assert.deepEqual(Object.fromEntries(data.devices.map((d) => [d.device_id, d.online])), {
      [id(1)]: true, [id(2)]: true, [id(3)]: false, [id(4)]: false,
    });
  } finally {
    Date.now = realNow;
  }
});

test('GET /list answers 503 on corrupted rows', async (t) => {
  const cases = [
    {label: 'zero last_seen_ms', ts: 0},
    {label: 'negative last_seen_ms', ts: -5},
    {label: 'future last_seen_ms', ts: Date.now() + 60000},
    {label: 'non-hex device_id', deviceId: 'z'.repeat(32)},
    {label: 'uppercase device_id', deviceId: 'F'.repeat(32)},
    {label: 'short device_id', deviceId: 'a'.repeat(31)},
    {label: 'invalid platform', platform: 'os2'},
    {label: 'invalid architecture', architecture: 'i386'},
    {label: 'zero samples', samples: 0},
    {label: 'negative samples', samples: -3},
  ];
  for (const {label, deviceId = id(1), ts = Date.now(), samples = 1,
               platform = 'darwin', architecture = 'arm64'} of cases) {
    await t.test(label, async () => {
      const env = makeEnv();
      await insert(env, deviceId, ts, samples, platform, architecture);
      const res = await list(env);
      assert.equal(res.status, 503);
      assert.deepEqual(await res.json(), {error: 'data_unavailable'});
    });
  }
});

test('GET /list answers 503 on duplicate device ids', async () => {
  const env = makeEnv(LOOSE_SCHEMA);
  const ts = Date.now();
  await insert(env, id(1), ts);
  await insert(env, id(1), ts, 1, 'linux', 'amd64');
  const res = await list(env);
  assert.equal(res.status, 503);
  assert.deepEqual(await res.json(), {error: 'data_unavailable'});
});

test('POST /observe answers 400 on malformed or invalid bodies', async () => {
  const env = makeEnv();
  const valid = {device_id: id(1), platform: 'darwin', architecture: 'arm64'};
  for (const body of ['{', '[]', '"text"', 'null', '5', '{}']) {
    const res = await postRaw(env, body);
    assert.equal(res.status, 400, 'body ' + body);
    assert.deepEqual(await res.json(), {error: 'bad_request'});
  }
  for (const body of [
    {device_id: id(1), platform: 'darwin'},
    {device_id: id(1), architecture: 'arm64'},
    {platform: 'darwin', architecture: 'arm64'},
  ]) {
    const res = await observe(env, body);
    assert.equal(res.status, 400);
    assert.deepEqual(await res.json(), {error: 'bad_request'});
  }
  for (const override of [
    {device_id: 'z'.repeat(32)},
    {device_id: 'F'.repeat(32)},
    {device_id: 'a'.repeat(31)},
    {device_id: 5},
    {device_id: null},
    {platform: 'osx'},
    {platform: 7},
    {platform: null},
    {architecture: 'x86_64'},
    {architecture: 7},
    {architecture: null},
    {extra: 1},
  ]) {
    const res = await observe(env, {...valid, ...override});
    assert.equal(res.status, 400, JSON.stringify(override));
    assert.deepEqual(await res.json(), {error: 'bad_request'});
  }
  assert.equal(await rowCount(env), 0);
});

test('unknown routes, methods and query strings answer 404', async () => {
  const env = makeEnv();
  for (const [method, path] of [
    ['GET', '/observe'],
    ['POST', '/list'],
    ['GET', '/'],
    ['GET', '/presence'],
    ['POST', '/observe?device_id=x'],
    ['GET', '/list?all=1'],
  ]) {
    const res = await worker.fetch(new Request(BASE + path, {method}), env);
    assert.equal(res.status, 404, method + ' ' + path);
    assert.deepEqual(await res.json(), {error: 'not_found'});
  }
});

test('storage failures answer 503 on both routes', async () => {
  const env = {DB: {prepare() { throw new Error('down'); }}};
  const observed = await observe(env, {device_id: id(1), platform: 'darwin', architecture: 'arm64'});
  assert.equal(observed.status, 503);
  assert.deepEqual(await observed.json(), {error: 'data_unavailable'});
  const listed = await list(env);
  assert.equal(listed.status, 503);
  assert.deepEqual(await listed.json(), {error: 'data_unavailable'});
});
