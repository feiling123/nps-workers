// Local foreground capture, called only by the parent process against the
// temporary D1. Never exposed as a Worker route, connection or service.
// Rejections throw before any write: invalid reports, platform or
// architecture changes, inactive devices, stale or duplicate reports and
// receive times that would regress the stored observation.
import {randomBytes} from 'node:crypto';
import assert from 'node:assert/strict';

const PLATFORMS=['darwin','linux','windows'];
const ARCHITECTURES=['arm64','amd64'];
// Evaluate eligibility and ordering inside the write, even for simultaneous callers.
const UPSERT = `
 INSERT INTO sync_summaries (device_id,last_success_ms,observed_ms,outcome)
 SELECT id,?,?,'ok' FROM devices
 WHERE id=? AND state='active' AND platform=? AND architecture=?
 ON CONFLICT(device_id) DO UPDATE SET
   last_success_ms=excluded.last_success_ms, observed_ms=excluded.observed_ms, outcome='ok'
 WHERE excluded.last_success_ms>sync_summaries.last_success_ms
   AND excluded.observed_ms>=sync_summaries.observed_ms`;

export async function recordLocal(db,report,now){
 assert.ok(typeof now==='number'&&Number.isSafeInteger(now)&&now>0,'now must be a safe positive UTC millisecond');
 assert.ok(typeof report==='object'&&report!==null&&!Array.isArray(report),'report must be an object');
 assert.deepEqual(Object.keys(report).sort(),['architecture','device_id','platform','reported_ms'],'report must only carry the four raw fields');
 assert.match(report.device_id,/^[0-9a-f]{32}$/,'device_id must be 32 lowercase hex digits');
 assert.ok(PLATFORMS.includes(report.platform),'platform must be darwin, linux or windows');
 assert.ok(ARCHITECTURES.includes(report.architecture),'architecture must be arm64 or amd64');
 assert.ok(Number.isSafeInteger(report.reported_ms)&&report.reported_ms>0&&report.reported_ms<=now,
  'reported_ms must be a safe positive UTC millisecond not later than now');
 const device_id=report.device_id;
 const device=await db.prepare("SELECT platform,architecture,state FROM devices WHERE id=?").bind(device_id).first();
 if(!device){
  // First observation: register the active device and its summary atomically.
  await db.batch([
   db.prepare("INSERT INTO devices(id,profile_ciphertext,platform,architecture,state,registered_ms) VALUES(?,?,?,?,'active',?)")
    .bind(device_id,Array.from(randomBytes(16)),report.platform,report.architecture,now),
   db.prepare("INSERT INTO sync_summaries VALUES(?,?,?,'ok')").bind(device_id,report.reported_ms,now),
  ]);
  return 'registered';
 }
 assert.equal(device.platform,report.platform,'existing device platform must match the report');
 assert.equal(device.architecture,report.architecture,'existing device architecture must match the report');
 assert.equal(device.state,'active','inactive devices reject updates');
 const update=await db.prepare(UPSERT).bind(report.reported_ms,now,device_id,report.platform,report.architecture).run();
 assert.equal(update.meta.changes,1,'inactive, stale or duplicate local observation, or regressing receive time');
 return 'updated';
}
