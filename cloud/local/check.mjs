// Isolated D1 integration fixture. No route for creating or updating devices.
// Inputs are local reports and short-lived test identities, never account data.
import {Miniflare} from 'miniflare';
import {build} from 'esbuild';
import {readFileSync,writeFileSync,rmSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {randomBytes,generateKeyPairSync,sign} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import assert from 'node:assert/strict';

const base = new URL('../../build/',import.meta.url);
// The optional --batch mode replays the R03 contract over build/batch-input.json
// (exactly 30 four-field raw reports). Without arguments the manual single
// observation fixture below keeps its previous behavior.
const mode=process.argv[2];
const batch=mode==='--batch';
const capture=mode==='--capture'||mode==='--capture-test'||mode==='--capture-errors';
if(process.argv.length>3 || (mode!==undefined&&!batch&&!capture)) throw new Error('invalid local test mode');
// A --batch run only publishes build/batch-output.json on success, so any
// output from an earlier run is removed before the new one starts.
if (batch) rmSync(new URL('batch-output.json',base),{force:true});
const now=Date.now();
const PLATFORMS=['darwin','linux','windows'];
const ARCHITECTURES=['arm64','amd64'];
function readBatchInput(){
 let source;
 try{ source=readFileSync(new URL('batch-input.json',base),'utf8'); }
 catch{ throw new Error('build/batch-input.json is required for --batch'); }
 const list=JSON.parse(source);
 assert.ok(Array.isArray(list)&&list.length===30,'batch input must be an array of exactly 30 reports');
 return list.map((report,index)=>{
  assert.ok(typeof report==='object'&&report!==null&&!Array.isArray(report),`report ${index+1} must be an object`);
  assert.deepEqual(Object.keys(report).sort(),['architecture','device_id','platform','reported_ms'],
   `report ${index+1} must only carry the four raw fields`);
  const device_id=(index+1).toString(16).padStart(32,'0');
  assert.equal(report.device_id,device_id,`report ${index+1} device_id must be integer ${index+1} in 32 lowercase hex digits`);
  assert.ok(PLATFORMS.includes(report.platform),`report ${index+1} platform must be darwin, linux or windows`);
  assert.ok(ARCHITECTURES.includes(report.architecture),`report ${index+1} architecture must be arm64 or amd64`);
  assert.ok(Number.isSafeInteger(report.reported_ms)&&report.reported_ms>1&&report.reported_ms<=now,
   `report ${index+1} reported_ms must be a safe positive UTC millisecond at or before the reference time`);
  return {device_id,platform:report.platform,architecture:report.architecture,reported_ms:report.reported_ms};
 });
}
const input=(batch||capture)?undefined:JSON.parse(readFileSync(new URL('observation.json',base),'utf8'));
if(!batch&&!capture){
 assert.deepEqual(Object.keys(input).sort(),['architecture','device_id','platform','reported_ms']);
 assert.match(input.device_id,/^[0-9a-f]{32}$/);
 assert.ok(PLATFORMS.includes(input.platform));
 assert.ok(ARCHITECTURES.includes(input.architecture));
 assert.ok(Number.isSafeInteger(input.reported_ms)&&input.reported_ms>0&&input.reported_ms<=now);
}
const reports=batch?readBatchInput():undefined;
const {privateKey,publicKey}=generateKeyPairSync('rsa',{modulusLength:2048});
const jwk=publicKey.export({format:'jwk'});
const issuer='https://fixture.cloudflareaccess.com';
const encode=obj=>Buffer.from(JSON.stringify(obj)).toString('base64url');
const seconds=Math.floor(now/1000);
const payload=encode({alg:'RS256',kid:'fixture'})+'.'+encode({
 sub:'local-check',aud:['local-inventory'],iss:issuer,type:'app',iat:seconds,exp:seconds+180
});
const proof=payload+'.'+sign('RSA-SHA256',Buffer.from(payload),privateKey).toString('base64url');
const {outputFiles}=await build({
 stdin:{contents:`
 import {createHandler} from './index.ts';
 import {createLocalJWKSet} from 'jose';
 const keys=createLocalJWKSet({keys:[${JSON.stringify({...jwk,kid:'fixture'})}]});
 export default { fetch:createHandler(()=>keys) };
 `,resolveDir:fileURLToPath(new URL('../worker/',import.meta.url))},
 bundle:true,format:'esm',platform:'browser',write:false,
});
const mf=new Miniflare({
 host:'127.0.0.1',port:0,modules:true,compatibilityDate:'2025-10-01',script:outputFiles[0].text,
 d1Databases:['DB'],d1Persist:false,
 bindings:{ADMIN_HOST:'inventory.example.invalid',ACCESS_ISSUER:issuer,ACCESS_AUD:'local-inventory',OWNER_SUB:'local-check'},
 outboundService:()=>new Response('External requests disabled',{status:403})
});
try{
 const db=await mf.getD1Database('DB');
 const sql=JSON.parse(execFileSync('python3',['-B',fileURLToPath(new URL('./statements.py',import.meta.url))],{encoding:'utf8'}));
 await db.batch(sql.map(text=>db.prepare(text)));
 const host='https://inventory.example.invalid';
 async function call(path,code=200){
  const res=await mf.dispatchFetch(path,{headers:{'Cf-Access-Jwt-Assertion':proof}});
  const result=await res.json();
  assert.equal(res.status,code,JSON.stringify(result));
  return result;
 }
 if(mode==='--capture-errors'){
  const {checkCapture}=await import('./capture-test.mjs');
  await checkCapture(db);
  const {recordLocal}=await import('./capture.mjs');
  const id=randomBytes(16).toString('hex');
  const sample={device_id:id,platform:'darwin',architecture:'arm64',reported_ms:now-5};
  for(const expected of ['registered','updated']){
   const attempts=await Promise.allSettled([recordLocal(db,sample,now),recordLocal(db,sample,now)]);
   assert.deepEqual(attempts.filter(r=>r.status==='fulfilled').map(r=>r.value),[expected]);
   assert.deepEqual(await call(host+'/v1/inventory/'+id),{...sample,observed_ms:now});
   sample.reported_ms++;
  }
  await db.prepare("UPDATE devices SET state='disabled' WHERE id=?").bind(id).run();
  await assert.rejects(recordLocal(db,sample,now));
  await call(host+'/v1/inventory/'+id,404);
  console.log('PASS: D1 local capture rejection, concurrent duplicates and disabled visibility');
 }else if(capture){
  const {foreground}=await import('./foreground.mjs');
  await foreground(db,id=>call(host+'/v1/inventory/'+id),mode==='--capture-test');
 }else if(batch){
  // The batch run starts from the empty database above.
  assert.deepEqual(await call(host+'/v1/summary'),{results:[]});
  // /v1/audit integration: the read-only SQL must answer with the newest 50
  // stored events in (occurred_at_ms, event_id) descending order and only
  // the published columns, never the identifying or version columns.
  assert.deepEqual(await call(host+'/v1/audit'),{results:[]});
  const AUDIT_ACTIONS=['login','register','policy_change','rotate','disable','restore','revoke','delete'];
  const AUDIT_REASONS=['denied','invalid','expired','conflict','unavailable','already_used','internal_error'];
  const hex=(value)=>value.toString(16).padStart(32,'0');
  // 52 synthetic events in thirteen groups of four sharing one timestamp, so
  // the tie-break runs on event_id; successes pair only with 'ok', failures
  // cycle every failure reason, policy_change carries version columns, login
  // omits the device and some failures omit the actor. The hex prefixes are
  // synthetic markers proving the sensitive columns never leak.
  const events=[];
  for(let i=1;i<=52;i++){
   const action=AUDIT_ACTIONS[(i-1)%8];
   const failure=i%4===0||i===19;
   const policy=action==='policy_change';
   events.push({
    event_id:i,
    // Shuffle timestamp groups so ORDER BY event_id alone cannot pass.
    occurred_at_ms:now-(1+(Math.floor((i-1)/4)*5)%13)*1000,
    correlation_id:hex(0xa11ce000+i),
    actor_id:failure&&Math.floor(i/4)%2===1?null:hex(0xc0ffee00+i),
    device_id:action==='login'?null:hex(0xdec10000+i),
    action,
    result:failure?'failure':'success',
    reason_code:failure?(i===19?'conflict':AUDIT_REASONS[Math.floor(i/4)%7]):'ok',
    version_before:policy&&!failure?i:null,
    version_after:policy&&!failure?i+1:null,
   });
  }
  await db.batch(events.map(event=>db.prepare(
   "INSERT INTO audit_events(event_id,occurred_at_ms,correlation_id,actor_id,device_id,action,result,reason_code,version_before,version_after) VALUES(?,?,?,?,?,?,?,?,?,?)"
  ).bind(event.event_id,event.occurred_at_ms,event.correlation_id,event.actor_id,event.device_id,event.action,event.result,event.reason_code,event.version_before,event.version_after)));
  // Expected values come from the event list itself, never from the response.
  const expected=events.slice()
   .sort((a,b)=>b.occurred_at_ms-a.occurred_at_ms||b.event_id-a.event_id)
   .slice(0,50)
   .map(({occurred_at_ms,action,result,reason_code})=>({occurred_at_ms,action,result,reason_code}));
  const audit=await call(host+'/v1/audit');
  assert.ok(Array.isArray(audit.results)&&audit.results.length===50,'audit must return only the newest 50 of the 52 stored events');
  audit.results.forEach((row,index)=>{
   assert.deepEqual(row,expected[index],`audit row ${index+1} must match the independently expected newest-first event`);
  });
  assert.deepEqual(Object.keys(audit),['results']);
  assert.doesNotMatch(JSON.stringify(audit),/a11ce|c0ffee|dec1|actor|correlation|device_id|version|event_id/,
   'audit responses must not carry identifying or version columns');
  console.log('PASS: local D1 audit ordering, newest 50 of 52 and public fields');
  // Only the local test runner seeds D1. The Worker remains read-only.
  const insert=db.prepare("INSERT INTO devices(id,profile_ciphertext,platform,architecture,state,registered_ms) VALUES(?,?,?,?,'active',?)");
  const save=(device_id,reported,observed)=>db.prepare(
   "INSERT INTO sync_summaries VALUES(?,?,?,'ok') ON CONFLICT(device_id) DO UPDATE SET last_success_ms=excluded.last_success_ms,observed_ms=excluded.observed_ms WHERE excluded.last_success_ms>sync_summaries.last_success_ms"
  ).bind(device_id,reported,observed).run();
  const snapshot=(device_id,code=200)=>call(host+'/v1/inventory/'+device_id,code);
  const output=[];
  for(const {device_id,platform,architecture,reported_ms} of reports){
   await insert.bind(device_id,Array.from(randomBytes(16)),platform,architecture,now).run();
   await save(device_id,reported_ms-1,now);
   const before=await snapshot(device_id);
   assert.deepEqual(before,{device_id,platform,architecture,reported_ms:reported_ms-1,observed_ms:now});
   await save(device_id,reported_ms,now);
   const after=await snapshot(device_id);
   assert.deepEqual(after,{device_id,platform,architecture,reported_ms,observed_ms:now});
   // A duplicate write carrying a later observed time, then a stale write,
   // must never overwrite the newest summary of this device.
   await save(device_id,reported_ms,now+1);
   assert.deepEqual(await snapshot(device_id),after);
   await save(device_id,reported_ms-1,now);
   assert.deepEqual(await snapshot(device_id),after);
   output.push({before,after});
  }
  assert.deepEqual(await call(host+'/v1/summary'),{results:[{state:'active',total:30}]});
  const disabled=reports[29].device_id;
  await db.prepare("UPDATE devices SET state='disabled' WHERE id=?").bind(disabled).run();
  assert.deepEqual(await snapshot(disabled,404),{error:'no_current_report'});
  for(const {after} of output){
   if(after.device_id!==disabled) assert.deepEqual(await snapshot(after.device_id),after);
  }
  assert.deepEqual(await call(host+'/v1/summary'),{results:[{state:'active',total:29},{state:'disabled',total:1}]});
  // The paired snapshots are only published after every check passed.
  writeFileSync(new URL('batch-output.json',base),JSON.stringify(output)+'\n',{mode:0o600});
  console.log('PASS: local workerd + D1, 30 synthetic batch reports, before/after read-only snapshots, duplicate and stale writes, summary counts, one disabled device, newest 50 of 52 audit events');
 }else{
  const id=input.device_id;
  const path=host+'/v1/inventory/'+id;
  const get=(code=200)=>call(path,code);
  await get(404);
  // Only the local test runner seeds D1. The Worker remains read-only.
  const insert=db.prepare("INSERT INTO devices(id,profile_ciphertext,platform,architecture,state,registered_ms) VALUES(?,?,?,?,'active',?)").bind(id,Array.from(randomBytes(16)),input.platform,input.architecture,now);
  await insert.run();
  await get(404);
  const save=(reported,observed)=>db.prepare(
  "INSERT INTO sync_summaries VALUES(?,?,?,'ok') ON CONFLICT(device_id) DO UPDATE SET last_success_ms=excluded.last_success_ms,observed_ms=excluded.observed_ms WHERE excluded.last_success_ms>sync_summaries.last_success_ms"
  ).bind(id,reported,observed).run();
  await save(input.reported_ms,now);
  const first=await get();
  assert.deepEqual(first,{...input,observed_ms:now});
  await save(input.reported_ms-1,now);
  assert.deepEqual(await get(),first);
  await db.prepare("UPDATE devices SET state='disabled' WHERE id=?").bind(id).run();
  await get(404);
  writeFileSync(new URL('status-report.json',base),JSON.stringify(first)+'\n',{mode:0o600});
  console.log('PASS: local workerd + D1, manual inventory fixture, missing, successful, stale and disabled observations');
 }
}finally{await mf.dispose()}
