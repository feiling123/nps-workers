// Route one local Swift client to the real management Worker in Miniflare.
// An optional --admin-path <path> argument moves both the stub and the Worker
// to a custom management prefix; the prefix is handed to the child as an
// extra --local-admin argument and through the ADMIN_PATH environment
// variable so the client can address the custom routes.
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
      if (req.url === devicesRoot && ++deviceReads > 2) {
        await new Promise(resolve => setTimeout(resolve, 250));
        if (res.destroyed) return;
      }
    }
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
    await seed.body?.cancel();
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
    assert.equal(deviceReads,3);
  }
} finally {
  server.close();
  server.closeAllConnections();
  await mf.dispose();
}
