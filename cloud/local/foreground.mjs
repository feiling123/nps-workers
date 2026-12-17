// Foreground-only bridge between two fixed local binaries. No device-facing route.
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {fileURLToPath} from 'node:url';
import assert from 'node:assert/strict';
import {recordLocal} from './capture.mjs';

const binary = name => fileURLToPath(new URL('../../build/' + name, import.meta.url));

export async function foreground(db, query, testing) {
  const view = spawn(binary('NPS Management.app/Contents/MacOS/NPSManagement'),
    testing ? ['--local-capture','--smoke-test'] : ['--local-capture'],
    {stdio:['pipe','inherit','inherit']});
  const source = spawn(binary('offline-report'), ['--local-sample'],
    {stdio:['ignore','pipe','inherit'],timeout:12000});
  const exited = child => once(child,'close').then(([code])=>code,()=>-1);
  const viewDone = exited(view);
  const sourceDone = exited(source);
  let interrupted = false;
  const stop = () => { interrupted = true; source.kill(); };
  view.stdin.on('error',stop);
  view.once('exit',stop);
  const timer = testing ? setTimeout(()=>view.kill(),20000) : null;
  try {
    let id, count=0;
    for await(const line of createInterface({input:source.stdout, crlfDelay:Infinity})) {
      assert.ok(!interrupted && count<4 && line.length<=1024);
      const report=JSON.parse(line);
      id ??= report.device_id;
      assert.equal(report.device_id,id);
      const now=Date.now();
      const result=await recordLocal(db,report,now);
      assert.equal(result,count===0?'registered':'updated');
      const snapshot=await query(id);
      assert.deepEqual(snapshot,{...report,observed_ms:now});
      view.stdin.write(JSON.stringify(snapshot)+'\n');
      console.log('Local D1 + Worker:',result,++count,'/ 4');
    }
    assert.equal(await sourceDone,0);
    assert.equal(count,4);
    assert.ok(!interrupted);
    view.stdin.end();
    if (!testing) console.log('本机采集已结束。关闭采集窗口即可退出并释放临时数据库。');
    assert.equal(await viewDone,0);
    console.log('PASS: foreground collection, one registration and three updates');
  } finally {
    clearTimeout(timer);
    if (source.exitCode===null) source.kill();
    if (view.exitCode===null) view.kill();
    await Promise.all([sourceDone,viewDone]);
  }
}
