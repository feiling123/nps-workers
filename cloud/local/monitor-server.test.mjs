import assert from 'node:assert/strict';
import test from 'node:test';
import {mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {request} from 'node:https';
import {init, add, load, revoke} from './monitor-setup.mjs';
import {start} from './monitor-server.mjs';

test('temporary monitor accepts local reports, preserves samples and honours revocation', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'monitor-test-'));
  const root = join(dir, 'server');
  const client = join(dir, 'device');
  let monitor;
  t.after(async () => {
    try { await monitor?.close(); } finally { rmSync(dir, {recursive:true, force:true}); }
  });
  init(root, '127.0.0.1:1024');
  const id = add(root, client);
  const open = () => start(root, {temporaryLoopback:true});
  monitor = await open();
  const observation = {platform:'darwin', architecture:'arm64'};
  function send(report) {
    const body = JSON.stringify(report);
    return new Promise((resolve, reject) => {
      const req = request({
        hostname:'127.0.0.1', port:monitor.port, path:'/presence', method:'POST', agent:false,
        ca:load(client, 'server-ca.pem'), cert:load(client, 'device.pem'), key:load(client, 'device.key'),
        headers:{'content-type':'application/json','content-length':Buffer.byteLength(body)},
        signal:AbortSignal.timeout(5000)
      }, res => {
        res.resume();
        res.on('end', () => resolve(res.statusCode));
        res.on('error', reject);
      });
      req.on('error', reject);
      req.end(body);
    });
  }
  assert.deepEqual((await monitor.list()).devices, []);
  assert.equal(await send({...observation, extra:true}), 400);
  assert.equal(await send(observation), 204);
  assert.equal(await send(observation), 429);
  const {devices} = await monitor.list();
  assert.equal(devices.length, 1);
  assert.equal(devices[0].device_id, id);
  assert.equal(devices[0].samples, 1);
  await monitor.close();
  monitor = null;
  monitor = await open();
  assert.equal((await monitor.list()).devices[0].device_id, id);
  revoke(root, id);
  assert.equal(await send(observation), 403);
  assert.deepEqual((await monitor.list()).devices, []);
});
