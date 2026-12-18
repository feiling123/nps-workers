// Two native client processes on one Mac, using a single local NPC echo service.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {createServer} from 'node:net';
import {createInterface} from 'node:readline';
import {makeRelay} from './local-fixture.mjs';

const token = randomBytes(32).toString('hex');
const relay = makeRelay({ADMIN_KEY:token, RELAY_PATH:'/tunnel'});
const headers = {authorization:'Bearer ' + token,'content-type':'application/json'};
const api = 'https://relay.test/admin/devices';
const children = new Set();
const echo = createServer(socket => {
  socket.on('error', () => socket.destroy());
  socket.pipe(socket);
});
function launch(binary, args) {
  const child = spawn('build/' + binary, args, {stdio:['pipe','pipe','inherit'], timeout:30000});
  children.add(child);
  const exit = once(child, 'exit');
  const lines = createInterface({input:child.stdout})[Symbol.asyncIterator]();
  return {
    send: line => child.stdin.write(line + '\n'),
    async expect(line) { assert.equal((await lines.next()).value, line); },
    async finished() { assert.deepEqual(await exit, [0, null]); }
  };
}
try {
  const {port} = await relay.ready;
  const res = await relay.dispatchFetch(api, {method:'POST',headers,body:JSON.stringify({name:'Shared'})});
  assert.equal(res.status,201);
  const device = await res.json();
  echo.listen(0, '127.0.0.1');
  await once(echo, 'listening');
  const npc = launch('proxy-npc', ['-ws','ws://127.0.0.1:' + port + '/tunnel',
    '-key',device.key,'-target','127.0.0.1:' + echo.address().port]);
  await npc.expect('ready');
  async function start(tag) {
    const mac = launch('multi-proxy-tests',[port,'--client',tag]);
    mac.send(device.key);
    await mac.expect('READY');
    return mac;
  }
  async function ping(...macs) {
    macs.forEach(mac => mac.send('PING'));
    await Promise.all(macs.map(mac => mac.expect('MATCH')));
  }
  const [one,two] = await Promise.all([start('first'), start('second')]);
  one.send('OPEN');
  two.send('OPEN');
  await ping(one,two);
  one.send('STOP');
  await one.finished();
  await ping(two);
  const replacement = await start('replacement');
  replacement.send('OPEN');
  await ping(replacement,two);
  two.send('ROTATE');
  replacement.send('ROTATE');
  const rotated = await relay.dispatchFetch(api + '/' + device.device_id + '/rotate', {
    method:'POST', headers:{...headers,'if-match':'"1"'}
  });
  assert.equal(rotated.status,201);
  await rotated.body.cancel();
  await Promise.all([two.finished(),replacement.finished(),npc.finished()]);
  console.log('PASS: two Swift processes, same device, independent streams, stop, rejoin and rotation');
} finally {
  for (const child of children) if (child.exitCode === null) child.kill();
  echo.close();
  await relay.dispose();
}
