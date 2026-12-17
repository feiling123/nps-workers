// Same-Mac demo. Temporary credentials, two foreground reporters, no external network.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createInterface} from 'node:readline';
import {setTimeout as delay} from 'node:timers/promises';
import {fileURLToPath} from 'node:url';
import {add, init, revoke} from './monitor-setup.mjs';
import {app, start} from './monitor-server.mjs';

const testing = process.argv[2] === '--test';
if (process.argv.length !== (testing ? 3 : 2)) throw Error('expected [--test]');
const binary = fileURLToPath(new URL('../../build/monitor', import.meta.url));
const temp = mkdtempSync(join(tmpdir(), 'nps-presence-'));
const root = join(temp, 'server');
const children = new Set();
const shutdown = new AbortController();
const {signal} = shutdown;
let server;

function launch(path, args, stdio) {
  const child = spawn(path, args, {stdio});
  children.add(child);
  child.done = once(child, 'close').then(([code]) => code, () => -1);
  child.done.then(() => children.delete(child));
  return child;
}
async function stop(child, sig) {
  if (!children.has(child)) return child.done;
  child.kill(sig);
  const timeout = setTimeout(() => child.kill('SIGKILL'), 3000);
  try { return await child.done; } finally { clearTimeout(timeout); }
}

async function check(view, reporters, ids) {
  const lines = createInterface({input:view.stdout})[Symbol.asyncIterator]();
  async function show(snapshot, expected) {
    view.stdin.write((typeof snapshot === 'string' ? snapshot : JSON.stringify(snapshot)) + '\n');
    const line = await lines.next();
    assert.equal(line.value, 'PRESENCE ' + expected);
  }
  async function waitFor(predicate) {
    const end = Date.now() + 24000;
    while (!signal.aborted && Date.now() < end) {
      const snapshot = await server.list();
      if (predicate(snapshot.devices)) return snapshot;
      await delay(200, undefined, {signal});
    }
    throw Error('timed out waiting for presence update');
  }
  const first = await waitFor(rows => rows.length === 2 && rows.every(d => d.online));
  assert.deepEqual(first.devices.map(d => d.device_id), [...ids].sort());
  await show(first, 'total=2 online=2');
  for (const invalid of [null, '{}', 'x'.repeat(65537)]) await show(invalid, 'unavailable');
  await show(first, 'total=2 online=2');
  assert.equal(await stop(reporters[0], 'SIGINT'), 0);
  const mixed = await waitFor(rows => rows.length === 2 &&
    rows.some(d => d.device_id === ids[0] && !d.online) &&
    rows.some(d => d.device_id === ids[1] && d.online && d.samples >= 2));
  await show(mixed, 'total=2 online=1');
  revoke(root, ids[1]);
  const after = await server.list();
  assert.deepEqual(after.devices.map(d => d.device_id), [ids[0]]);
  await show(after, 'total=1 online=0');
  view.stdin.end();
  assert.equal(await view.done, 0);
  console.log('PASS: two local mTLS reporters, D1, AppKit, invalid input, recovery, offline and removal');
}

async function display(view) {
  while (!signal.aborted && children.has(view)) {
    let snapshot;
    try { snapshot = await server.list(); } catch { snapshot = null; }
    if (!view.stdin.destroyed && !view.stdin.writableNeedDrain)
      view.stdin.write(JSON.stringify(snapshot) + '\n');
    await delay(1000, undefined, {signal});
  }
  if (!signal.aborted && await view.done !== 0) throw Error('presence window failed');
}

const interrupt = () => shutdown.abort();
process.once('SIGINT', interrupt);
process.once('SIGTERM', interrupt);
try {
  // The certificate only binds the loopback IP. Publish the OS-selected port before issuing clients.
  init(root, '127.0.0.1:1024');
  server = await start(root, {temporaryLoopback:true});
  writeFileSync(join(root, 'address.txt'), '127.0.0.1:' + server.port + '\n');
  const dirs = ['first', 'second'].map(name => join(temp, name));
  const ids = dirs.map(dir => add(root, dir));
  const reporters = dirs.map(dir => launch(binary, [dir], ['ignore', testing ? 'ignore' : 'inherit', 'inherit']));
  const view = launch(app, testing ? ['--presence','--smoke-test'] : ['--presence'],
    ['pipe', testing ? 'pipe' : 'inherit', 'inherit']);
  view.stdin.on('error', () => {}); // The user may close the window during a refresh.
  if (testing) {
    const deadline = setTimeout(() => { view.kill('SIGKILL'); shutdown.abort(); }, 45000);
    try { await check(view, reporters, ids); } finally { clearTimeout(deadline); }
  } else {
    console.log('同机演示 · 两个本机进程。关闭窗口或按 Ctrl+C 结束。');
    await display(view);
  }
} catch (err) {
  if (testing || err.name !== 'AbortError') throw err;
} finally {
  await Promise.all([...children].map(c => stop(c, 'SIGTERM')));
  try { await server?.close(); } finally { rmSync(temp, {recursive:true, force:true}); }
}
