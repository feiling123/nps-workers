// R06 regression harness for the one-shot local capture of R05. The caller
// passes an already migrated, empty temporary D1 database. No services or
// routes are started: only the local D1 handle and assertions are used.
import assert from 'node:assert/strict';
import {recordLocal} from './capture.mjs';

export async function checkCapture(db){
 const id='e'.repeat(32);
 const t=1700000000000;
 const report=(overrides={})=>({device_id:id,platform:'linux',architecture:'amd64',reported_ms:t,...overrides});
 const device=()=>db.prepare("SELECT platform,architecture,state FROM devices WHERE id=?").bind(id).first();
 const summary=()=>db.prepare("SELECT last_success_ms,observed_ms FROM sync_summaries WHERE device_id=?").bind(id).first();
 const devicesTotal=()=>db.prepare("SELECT COUNT(*) AS total FROM devices").first();

 // Invalid first reports and an invalid reference time are rejected before
 // any write and leave no device behind.
 for(const bad of [
  null,'text',[],42,
  {device_id:id,platform:'linux',architecture:'amd64'},
  {...report(),extra:1},
  report({device_id:'X'.repeat(32)}),
  report({platform:'android'}),
  report({architecture:'x86'}),
  report({reported_ms:0}),
  report({reported_ms:-1}),
  report({reported_ms:1.5}),
  report({reported_ms:'1000'}),
  report({reported_ms:2**53}),
  report({reported_ms:t+1}),
 ]){
  await assert.rejects(()=>recordLocal(db,bad,t));
 }
 await assert.rejects(()=>recordLocal(db,report(),t+0.5));
 assert.deepEqual(await devicesTotal(),{total:0});
 assert.equal(await device(),null);
 assert.equal(await summary(),null);

 // A valid report registers the active device, a strictly newer one updates it.
 assert.equal(await recordLocal(db,report(),t),'registered');
 assert.deepEqual(await device(),{platform:'linux',architecture:'amd64',state:'active'});
 assert.equal(await recordLocal(db,report({reported_ms:t+400}),t+500),'updated');
 const stored={last_success_ms:t+400,observed_ms:t+500};
 assert.deepEqual(await summary(),stored);

 // Stale, duplicate, changed platform or architecture and a regressing receive
 // time are all rejected without touching the stored rows.
 await assert.rejects(()=>recordLocal(db,report({reported_ms:t+400}),t+600),/stale or duplicate/);
 await assert.rejects(()=>recordLocal(db,report({reported_ms:t+100}),t+600),/stale or duplicate/);
 await assert.rejects(()=>recordLocal(db,report({reported_ms:t+450,platform:'windows'}),t+600),/platform/);
 await assert.rejects(()=>recordLocal(db,report({reported_ms:t+450,architecture:'arm64'}),t+600),/architecture/);
 await assert.rejects(()=>recordLocal(db,report({reported_ms:t+420}),t+450),/regress/);
 assert.deepEqual(await summary(),stored);
 assert.deepEqual(await device(),{platform:'linux',architecture:'amd64',state:'active'});

 // A disabled device rejects further updates and keeps its last record.
 await db.prepare("UPDATE devices SET state='disabled' WHERE id=?").bind(id).run();
 await assert.rejects(()=>recordLocal(db,report({reported_ms:t+600}),t+700),/inactive/);
 assert.deepEqual(await summary(),stored);
 assert.equal((await device()).state,'disabled');
 assert.deepEqual(await devicesTotal(),{total:1});
 console.log('PASS: capture regression — invalid first reports leave no device, registration and update, stale, duplicate, changed fields, receive-time regression and disabled rejections keep the stored record');
}
