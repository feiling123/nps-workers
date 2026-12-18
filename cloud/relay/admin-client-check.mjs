// Route one local Swift client to the real management Worker in Miniflare.
// An optional --admin-path <path> argument moves both the stub and the Worker
// to a custom management prefix; the prefix is handed to the child as an
// extra --local-admin argument and through the ADMIN_PATH environment
// variable so the client can address the custom routes. In --window-test the
// stub advances the real list snapshot after the first round, so the later
// refresh rounds must keep the client's selection and any draft.
import {createServer} from 'node:http';
import {randomBytes} from 'node:crypto';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import assert from 'node:assert/strict';
import {makeRelay} from './local-fixture.mjs';

const argv = process.argv.slice(2);
const pathFlag = argv.indexOf('--admin-path');
const adminPath = pathFlag >= 0 ? argv.splice(pathFlag, 2)[1] : '/admin';
assert.ok(/^\/[A-Za-z0-9_-]{1,32}(\/[A-Za-z0-9_-]{1,32}){0,3}$/.test(adminPath) && adminPath.length <= 64,
  'invalid --admin-path');
const mode = argv[0] ?? '--client';
assert.ok(['--client','--demo','--window-test'].includes(mode));
const key = randomBytes(32).toString('hex');
const mf = makeRelay({ADMIN_KEY:key, ADMIN_PATH:adminPath});
const devicesRoot = adminPath + '/devices';
const auditPath = adminPath + '/audit';
const redirectProbe = '/redirect' + devicesRoot;
let redirected = false;
let lostRotation = false;
let auditReads = 0;
let deviceReads = 0;
let seededId = '';
let advanced = false;
const server = createServer(async (req, res) => {
  try {
    if (!(req.url === devicesRoot || req.url.startsWith(devicesRoot + '/')) &&
        req.url !== auditPath && req.url !== redirectProbe && req.url !== '/unexpected') {
      res.writeHead(404).end();
      return;
    }
    if (req.headers.authorization !== 'Bearer ' + key && mode !== '--client') {
      res.writeHead(401).end();
      return;
    }
    if (req.url === redirectProbe) {
      res.writeHead(302, {location:'/unexpected'}).end();
      return;
    }
    if (req.url === '/unexpected') redirected = true;
    if (mode === '--window-test') {
      if (req.url === auditPath) auditReads++;
      // Refresh scenario: the first two rounds belong to the conflict-recovery
      // flow; from the third round on the stub advances the real snapshot
      // (revision 2 → 3, changed name; deviceReads is still 2 when the third
      // request arrives because it increments below). That round is also the
      // deliberate disconnect-during-request case, so the advance runs before
      // the delay and never depends on the response being delivered.
      if (req.method === 'GET' && req.url === devicesRoot && deviceReads === 2 && !advanced) {
        advanced = true;
        const change = await mf.dispatchFetch('https://relay.test' + devicesRoot + '/' + seededId, {
          method:'PATCH', headers:{authorization:'Bearer ' + key, 'content-type':'application/json', 'if-match':'"2"'},
          body:JSON.stringify({name:'演示设备改名'})
        });
        assert.equal(change.status, 204, 'advance snapshot');
        await change.body?.cancel();
      }
      if (req.url === devicesRoot && ++deviceReads > 2) {
        await new Promise(resolve => setTimeout(resolve, 250));
        if (res.destroyed) return;
      }
    }
    const network = req.headers['x-nps-device-network'];
    assert.equal(network, req.method === 'GET' && req.url === devicesRoot ? '1' : undefined);
    const parts = [];
    let size = 0;
    for await (const chunk of req) {
      size += chunk.length;
      if (size > 2048) { res.writeHead(413).end(); return; }
      parts.push(chunk);
    }
    const response = await mf.dispatchFetch('https://relay.test' + req.url, {
      method:req.method,
      headers:{authorization:req.headers.authorization ?? '', 'content-type':'application/json',
        ...(network ? {'X-NPS-Device-Network':network} : {}),
        ...(req.headers['if-match'] ? {'if-match':req.headers['if-match']} : {})},
      body:parts.length ? Buffer.concat(parts) : undefined
    });
    // Simulate a gateway losing the first successful rotation after commit.
    if (mode === '--client' && !lostRotation && req.url.endsWith('/rotate') && response.status === 201) {
      lostRotation = true;
      await response.body?.cancel();
      res.writeHead(503).end();
      return;
    }
    res.writeHead(response.status, {'content-type':'application/json','cache-control':'no-store'});
    res.end(Buffer.from(await response.arrayBuffer()));
  } catch { res.writeHead(500).end(); }
});
try {
  server.listen(0, '127.0.0.1');
  await once(server,'listening');
  const port = String(server.address().port);
  const clientArgs = mode === '--client' ? [port] : ['--local-admin', port];
  if (adminPath !== '/admin') clientArgs.push(adminPath);
  if (mode === '--window-test') clientArgs.push('--smoke-test');
  if (mode !== '--client') {
    const seed = await mf.dispatchFetch('https://relay.test' + devicesRoot, {
      method:'POST',headers:{authorization:'Bearer ' + key,'content-type':'application/json'},
      body:JSON.stringify({name:'演示设备'})
    });
    assert.equal(seed.status,201);
    seededId = (await seed.json()).device_id;
  }
  const child = spawn(mode === '--client' ? 'build/admin-client-tests' : 'build/NPS Management.app/Contents/MacOS/NPSManagement',
    clientArgs, {stdio:['pipe','inherit','inherit'], timeout:mode === '--demo' ? 0 : 30000,
      env:{...process.env, ADMIN_PATH:adminPath}});
  const stop = () => child.kill();
  process.once('SIGINT', stop);
  process.once('SIGTERM', stop);
  child.stdin.end(key + '\n');
  const [code, signal] = await once(child,'close');
  if (mode !== '--demo' || !signal) assert.equal(code,0);
  assert.equal(redirected,false);
  if (mode === '--client') assert.ok(lostRotation);
  if (mode === '--window-test') {
    assert.equal(auditReads,1);
    // The original three-read flow stays; the refresh scenario may add rounds.
    assert.ok(deviceReads >= 3, 'device list rounds: ' + deviceReads);
    assert.ok(advanced, 'snapshot advanced between refresh rounds');
  }
} finally {
  server.close();
  server.closeAllConnections();
  await mf.dispose();
}
