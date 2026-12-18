// Run the real foreground clients against a temporary local managed Worker.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {createServer} from 'node:net';
import {setTimeout as delay} from 'node:timers/promises';
import {makeRelay} from './local-fixture.mjs';

const token = randomBytes(32).toString('hex');
const mf = makeRelay({ADMIN_KEY:token, RELAY_PATH:'/tunnel'});
const devices = 'https://relay.test/admin/devices';
const headers = {authorization:'Bearer ' + token, 'content-type':'application/json'};
let npc;
try {
  const {port} = await mf.ready;
  const created = await mf.dispatchFetch(devices, {method:'POST', headers, body:JSON.stringify({name:'Local'})});
  assert.equal(created.status, 201);
  const device = await created.json();
  async function waitForSides(npc, mac) {
    for (let i = 0; i < 100; i++) {
      const response = await mf.dispatchFetch(devices, {headers});
      const {devices:[row]} = await response.json();
      if (row.sides.npc === npc && row.sides.mac === mac) return;
      await delay(50);
    }
    assert.fail('Unexpected NPC or Mac connection state');
  }
  async function scenario(name) {
    const child = spawn('build/proxy-lifecycle', [port, name], {stdio:['pipe','pipe','inherit'], timeout:20000});
    const done = once(child, 'exit');
    child.stdin.end(device.key + '\n');
    let revoked = false;
    for await (const data of child.stdout) {
      process.stdout.write(data);
      if (name === 'revoke' && !revoked && data.toString().includes('REVOKE')) {
        const result = await mf.dispatchFetch(devices + '/' + device.device_id, {
          method:'DELETE', headers:{...headers, 'if-match':'"1"'}
        });
        assert.equal(result.status, 204);
        revoked = true;
      }
    }
    assert.deepEqual(await done, [0, null], name);
    if (name === 'revoke') assert.ok(revoked);
  }
  await scenario('offline');
  await waitForSides(false, false);
  const server = createServer().listen(0, '127.0.0.1');
  await once(server, 'listening');
  const echoPort = String(server.address().port);
  await new Promise(resolve => server.close(resolve));
  npc = spawn('build/proxy-npc', ['-ws','ws://127.0.0.1:' + port + '/tunnel/',
    '-key', device.key, '-target', '127.0.0.1:' + echoPort], {stdio:['ignore','pipe','inherit'], timeout:60000});
  const npcExit = once(npc, 'exit');
  await waitForSides(true, false);
  for (const name of ['cancel','refused']) {
    await scenario(name);
    await waitForSides(true, false);
  }
  // The Swift test starts its own echo server on the previously closed port.
  const client = spawn('build/proxy-e2e', ['127.0.0.1',port,'0',echoPort,device.key,device.device_id,'/tunnel'],
    {stdio:'inherit',timeout:30000});
  assert.deepEqual(await once(client, 'exit'), [0, null]);
  await waitForSides(true, false);
  await scenario('revoke');
  assert.deepEqual(await npcExit, [0, null]);
} finally {
  if (npc && npc.exitCode === null) npc.kill();
  await mf.dispose();
}
