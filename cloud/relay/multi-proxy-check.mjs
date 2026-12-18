// Drive three managed devices through one local relay Worker: every device
// gets an independent loopback TCP backend (each "ping" line answers the
// device letter A/B/C and the connection stays open) plus its own
// build/proxy-npc. build/multi-proxy-tests then exercises the three local
// proxies; a standalone REVOKE_B line on its stdout triggers the device B
// deletion. Keys and the admin token are never printed (echo is redacted).
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {once} from 'node:events';
import {createServer} from 'node:net';
import {randomBytes} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';
import {makeRelay} from './local-fixture.mjs';

const examplePorts = process.argv.includes('--example-ports');
const letters = ['A', 'B', 'C'];
const token = randomBytes(32).toString('hex');
const mf = makeRelay({ADMIN_KEY:token, RELAY_PATH:'/tunnel'});
const devicesUrl = 'https://relay.test/admin/devices';
const headers = {authorization:'Bearer ' + token, 'content-type':'application/json'};
const secrets = [token];

function withTimeout(promise, ms, label) {
  let timer;
  const timeout = new Promise((_, reject) => { timer = setTimeout(() => reject(new Error('timeout: ' + label)), ms); });
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

// One backend per device: every "ping" line answers the device letter and the
// connection stays open for repeated pings.
function letterBackend(letter) {
  return createServer(socket => {
    let buffer = '';
    socket.on('data', chunk => {
      buffer += chunk;
      for (let index = buffer.indexOf('\n'); index >= 0; index = buffer.indexOf('\n')) {
        if (buffer.slice(0, index) === 'ping') socket.write(letter + '\n');
        buffer = buffer.slice(index + 1);
      }
    });
  });
}

async function listDevices() {
  const response = await mf.dispatchFetch(devicesUrl, {headers});
  assert.equal(response.status, 200);
  return (await response.json()).devices;
}

const npcs = [];
const exits = [];
const backends = [];
let client;
try {
  const {port} = await mf.ready;
  const devices = [];
  for (const letter of letters) {
    const created = await mf.dispatchFetch(devicesUrl, {method:'POST', headers, body:JSON.stringify({name:letter})});
    assert.equal(created.status, 201, 'create ' + letter);
    const device = await created.json();
    secrets.push(device.key);
    devices.push(device);
  }
  for (const [index, device] of devices.entries()) {
    const backend = letterBackend(letters[index]);
    backend.listen(0, '127.0.0.1');
    await withTimeout(once(backend, 'listening'), 5000, 'backend ' + letters[index]);
    backends.push(backend);
    npcs.push(spawn('build/proxy-npc', ['-ws','ws://127.0.0.1:' + port + '/tunnel/',
      '-key', device.key],
      {stdio:['ignore','pipe','inherit'], timeout:120000}));
    exits.push(once(npcs[index], 'exit'));
  }
  let ready = false;
  for (let attempt = 0; attempt < 200 && !ready; attempt++) {
    const rows = await listDevices();
    ready = devices.every(device => rows.find(row => row.device_id === device.device_id)?.sides.npc === true);
    if (!ready) await delay(50);
  }
  assert.ok(ready, 'three NPCs ready');
  client = spawn('build/multi-proxy-tests', [port, ...backends.map(b => String(b.address().port)),
    ...(examplePorts ? ['--example-ports'] : [])],
    {stdio:['pipe','pipe','inherit'], timeout:90000});
  const clientExit = once(client, 'exit');
  client.stdin.end(JSON.stringify(devices.map(device => device.key)) + '\n');
  let revoked = false;
  const echo = (line) => {
    let safe = line;
    for (const secret of secrets) if (safe.includes(secret)) safe = safe.split(secret).join('<redacted>');
    process.stdout.write(safe + '\n');
  };
  for await (const line of createInterface({input:client.stdout})) {
    echo(line);
    if (line === 'REVOKE_B' && !revoked) {
      const rows = await listDevices();
      const row = rows.find(entry => entry.device_id === devices[1].device_id);
      assert.ok(row, 'device B listed');
      const result = await mf.dispatchFetch(devicesUrl + '/' + devices[1].device_id, {
        method:'DELETE', headers:{...headers, 'if-match':'"' + row.revision + '"'}
      });
      assert.equal(result.status, 204, 'delete device B');
      revoked = true;
    }
  }
  assert.deepEqual(await clientExit, [0, null], 'multi-proxy-tests exit');
  assert.ok(revoked, 'REVOKE_B observed');
  // A and C stay healthy: their NPCs are still connected and only B is gone.
  const remaining = await listDevices();
  assert.deepEqual(remaining.map(row => row.name).sort(), ['A', 'C']);
  for (const row of remaining) assert.equal(row.sides.npc, true, 'npc ' + row.name);
  assert.equal(npcs[0].exitCode, null);
  assert.equal(npcs[2].exitCode, null);
  assert.deepEqual(await withTimeout(exits[1], 10000, 'npc B exit'), [0, null]);
} finally {
  if (client && client.exitCode === null) client.kill();
  for (const npc of npcs) if (npc.exitCode === null) npc.kill();
  for (const backend of backends) {
    backend.closeAllConnections?.();
    backend.close();
  }
  await mf.dispose();
}
