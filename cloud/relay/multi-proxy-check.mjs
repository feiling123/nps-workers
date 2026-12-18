// Drive three managed devices through one local relay Worker: every device
// gets an independent loopback TCP backend (each "ping" line answers the
// device letter A/B/C and the connection stays open) plus its own
// build/proxy-npc. build/multi-proxy-tests then exercises the three local
// proxies; a standalone REVOKE_B line on its stdout triggers the device B
// deletion. The driver also checks A from the outside: traffic while running,
// the listener gone after the stop, and the same port answering again after
// the restart. Keys and the admin token are never printed (echo is redacted).
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {once} from 'node:events';
import {connect, createServer} from 'node:net';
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

// Minimal external proxy clients (HTTP CONNECT and no-auth SOCKS5) so the
// driver can verify a listener from outside the Swift process, plus port
// probes for the stop/restart lifecycle.
function openSocket(port) {
  return new Promise(resolve => {
    const socket = connect(port, '127.0.0.1');
    socket.once('connect', () => resolve(socket));
    socket.once('error', () => resolve(null));
  });
}

function collect(socket, enough) {
  return new Promise((resolve, reject) => {
    let buffer = Buffer.alloc(0);
    const onData = chunk => {
      buffer = Buffer.concat([buffer, chunk]);
      if (enough(buffer)) {
        socket.off('data', onData);
        socket.off('error', onError);
        resolve(buffer);
      }
    };
    const onError = error => {
      socket.off('data', onData);
      reject(error);
    };
    socket.on('data', onData);
    socket.once('error', onError);
  });
}

async function externalPing(port, backend, letter, socks) {
  const socket = await openSocket(port);
  assert.ok(socket, 'proxy listener reachable on ' + port);
  try {
    if (socks) {
      socket.write(Buffer.from([5, 1, 0]));
      const greeting = await withTimeout(collect(socket, data => data.length >= 2), 5000, 'socks greeting');
      assert.deepEqual([...greeting], [5, 0]);
      socket.write(Buffer.from([5, 1, 0, 1, 127, 0, 0, 1, backend >> 8, backend & 0xff]));
      const reply = await withTimeout(collect(socket, data => data.length >= 10), 5000, 'socks connect reply');
      assert.equal(reply[1], 0, 'socks connect accepted');
    } else {
      socket.write(`CONNECT 127.0.0.1:${backend} HTTP/1.1\r\n\r\n`);
      const header = (await withTimeout(collect(socket, data => data.includes('\r\n\r\n')), 5000, 'http connect reply')).toString();
      assert.match(header, /HTTP\/1\.[01] 2\d\d/);
    }
    socket.write('ping\n');
    const answer = (await withTimeout(collect(socket, data => data.includes(10)), 5000, 'ping answer')).toString();
    assert.equal(answer.trim(), letter);
  } finally {
    socket.destroy();
  }
}

async function waitForPort(port, open) {
  for (let attempt = 0; attempt < 200; attempt++) {
    const socket = await openSocket(port);
    if (socket) socket.destroy();
    if (!!socket === open) return true;
    await delay(50);
  }
  return false;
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
  // stdin 保持打开：测试在同步点读取 EXTERNAL_DONE 命令（R12J 同步协议）。
  client.stdin.write(JSON.stringify(devices.map(device => device.key)) + '\n');
  let revoked = false;
  let proxyPort = 0;
  const echo = (line) => {
    let safe = line;
    for (const secret of secrets) if (safe.includes(secret)) safe = safe.split(secret).join('<redacted>');
    process.stdout.write(safe + '\n');
  };
  for await (const line of createInterface({input:client.stdout})) {
    echo(line);
    const announced = /^PASS: .* 127\.0\.0\.1:(\d+)$/.exec(line);
    if (announced && !proxyPort) proxyPort = Number(announced[1]);
    // 同步点：三个监听就绪，外部探活后才继续内部流程。
    if (line === 'EXTERNAL_PROBE_READY') {
      assert.ok(proxyPort, 'A proxy port observed');
      await externalPing(proxyPort, backends[0].address().port, 'A', false);
      client.stdin.write('EXTERNAL_DONE\n');
      continue;
    }
    // A 停止：监听必须已关闭（无竞态：先停后打印）。
    if (line === 'A_STOPPED') {
      assert.ok(await waitForPort(proxyPort, false), 'A listener closed after stop');
      continue;
    }
    // 同步点：同端口重启完成，外部验证后收尾。
    if (line === 'A_RESTARTED') {
      assert.ok(await waitForPort(proxyPort, true), 'A listener reopened on the same port');
      await externalPing(proxyPort, backends[0].address().port, 'A', true);
      client.stdin.write('EXTERNAL_DONE\n');
      continue;
    }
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
  client.stdin.end();
  assert.deepEqual(await clientExit, [0, null], 'multi-proxy-tests exit');
  assert.ok(revoked, 'REVOKE_B observed');
  assert.ok(proxyPort, 'A proxy port observed');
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
