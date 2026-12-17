import test from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import {readFileSync,readdirSync} from 'node:fs';
import {generateKeyPair, SignJWT} from 'jose';
import worker,{createHandler} from '../index.ts';

const db=new DatabaseSync(':memory:');
for(const name of readdirSync(new URL('../../migrations/',import.meta.url)).filter(name=>/^\d{4}_.*\.sql$/.test(name)).sort()){
 db.exec(readFileSync(new URL('../../migrations/'+name,import.meta.url),'utf8'));
}
db.prepare("INSERT INTO devices VALUES (?,?,'linux','amd64','demo','active',0)").run('1'.repeat(32),Buffer.from('private-fixture'));
db.prepare("INSERT INTO audit_events (occurred_at_ms,actor_id,correlation_id,action,result,reason_code) VALUES (0,?,?,'login','success','ok')").run('2'.repeat(32),'3'.repeat(32));
const env={ADMIN_HOST:'console.example.invalid',ACCESS_ISSUER:'https://demo.cloudflareaccess.com',
 ACCESS_AUD:'local-app',OWNER_SUB:'local-owner',DB:{prepare(sql){return {async all(){return {results:db.prepare(sql).all()}},bind(...args){return {async first(){return db.prepare(sql).get(...args)}}}}}}};
const {publicKey,privateKey}=await generateKeyPair('RS256');
const handle=createHandler(()=>async()=>publicKey);
async function assertion(overrides={}){
 const now=Math.floor(Date.now()/1000);
 return new SignJWT({sub:env.OWNER_SUB,type:'app',iat:now,exp:now+60,iss:env.ACCESS_ISSUER,aud:[env.ACCESS_AUD],...overrides})
 .setProtectedHeader({alg:'RS256'}).sign(privateKey);
}
function req(path,token,method='GET'){
 return new Request('https://'+env.ADMIN_HOST+path,{method,headers:token?{'Cf-Access-Jwt-Assertion':token}:{}});
}
test('missing identity and missing configuration are denied without data access',async()=>{
 assert.equal((await worker.fetch(req('/v1/me'),env)).status,401);
 assert.equal((await worker.fetch(req('/v1/me'),{})).status,503);
 assert.equal((await handle(req('/v1/me'),{...env,ADMIN_HOST:'other.example.invalid'})).status,403);
});
test('expired, wrong audience, wrong issuer, non-owner and non-application assertions fail closed',async()=>{
 for(const [claims,status] of [[{exp:1},401],[{aud:'other'},401],[{iss:'https://example.invalid'},401],[{sub:'someone-else'},403],[{type:'org'},403]]){
  const response=await handle(req('/v1/summary',await assertion(claims)),env);
  assert.equal(response.status,status);
  assert.doesNotMatch(await response.text(),/results/);
 }
});
test('signed local owner identity has a bounded read-only view',async()=>{
 const token=await assertion();
 const me=await handle(req('/v1/me',token),env);
 assert.equal((await me.json()).readOnly,true);
 assert.match(me.headers.get('cache-control'),/no-store/);
 const summary=await handle(req('/v1/summary',token),env);
 assert.deepEqual(await summary.json(),{results:[{state:'active',total:1}]});
 const audit=await handle(req('/v1/audit',token),env);
 assert.deepEqual(await audit.json(),{results:[{occurred_at_ms:0,action:'login',result:'success',reason_code:'ok'}]});
 assert.equal((await handle(req('/v1/audit',token,'POST'),env)).status,405);
 assert.equal((await handle(req('/v1/other',token),env)).status,404);
});
test('missing D1 produces an explicit unavailable state',async()=>{
 const r=await handle(req('/v1/audit',await assertion()),{...env,DB:undefined});
 assert.equal(r.status,503);
 assert.deepEqual(await r.json(),{error:'data_unavailable'});
});
test('only owner can export a successful report for an active device, with no stale status fallback', async()=>{
 const id='1'.repeat(32), route='/v1/inventory/'+id;
 const token=await assertion();
 const snapshot=()=>handle(req(route,token),env);
 assert.equal((await snapshot()).status,404);
 db.prepare("INSERT INTO sync_summaries VALUES (?,1000,1001,'ok')").run(id);
 assert.equal((await handle(req(route),env)).status,401);
 assert.equal((await handle(req(route,await assertion({sub:'other'})),env)).status,403);
 assert.deepEqual(await (await snapshot()).json(),{device_id:id,platform:'linux',architecture:'amd64',reported_ms:1000,observed_ms:1001});
 db.exec("UPDATE sync_summaries SET outcome='unavailable'");
 assert.equal((await snapshot()).status,404);
 db.exec("UPDATE devices SET state='disabled'; UPDATE sync_summaries SET outcome='ok'");
 assert.equal((await snapshot()).status,404);
});
test('corrupted stored rows are reported as missing without leaking stored material',async()=>{
 const id='4'.repeat(32), route='/v1/inventory/'+id, token=await assertion();
 db.prepare("INSERT INTO devices VALUES (?,?,'linux','amd64','demo','active',0)").run(id,Buffer.from('leak-fixture'));
 db.prepare("INSERT INTO sync_summaries VALUES (?,2000,2001,'ok')").run(id);
 for(const sql of [
  "UPDATE sync_summaries SET last_success_ms=2001, observed_ms=2000 WHERE device_id=?",
  "UPDATE sync_summaries SET last_success_ms=0 WHERE device_id=?",
  "UPDATE devices SET platform='unknown' WHERE id=?",
  "UPDATE devices SET architecture='unknown' WHERE id=?",
 ]){
  db.prepare("UPDATE sync_summaries SET last_success_ms=2000, observed_ms=2001 WHERE device_id=?").run(id);
  db.prepare("UPDATE devices SET platform='linux', architecture='amd64' WHERE id=?").run(id);
  assert.equal((await handle(req(route,token),env)).status,200);
  db.exec('PRAGMA ignore_check_constraints=ON');
  try { db.prepare(sql).run(id); }
  finally { db.exec('PRAGMA ignore_check_constraints=OFF'); }
  const response=await handle(req(route,token),env);
  assert.equal(response.status,404);
  const body=await response.text();
  assert.deepEqual(JSON.parse(body),{error:'no_current_report'});
  assert.doesNotMatch(body,/4{32}|2000|2001|linux|amd64|leak-fixture/);
 }
});
test('report rows outside the published contract never reach the response',async()=>{
 const token=await assertion(), id='a'.repeat(32), secret='leak-fixture-5';
 const good={device_id:id,platform:'linux',architecture:'amd64',reported_ms:2000,observed_ms:2001};
 const dbRow=(row)=>({prepare(){return {bind(){return {async first(){return row}}}}}});
 for(const row of [
  {...good,observed_ms:Date.now()+86400000},
  {...good,device_id:"b".repeat(32)},
  {...good,reported_ms:2**53,observed_ms:2**53},
  {...good,reported_ms:'2000'},
  {...good,observed_ms:undefined},
  {...good,platform:'LINUX'},
  {...good,platform:'android'},
  {...good,architecture:'x86'},
  {...good,device_id:id.toUpperCase()},
  {...good,device_id:id.slice(0,31)},
  {...good,reported_ms:0},
  {...good,reported_ms:2002,observed_ms:2001},
  null,
  'unexpected row',
 ]){
  const response=await handle(req('/v1/inventory/'+id,token),{...env,DB:dbRow(row)});
  assert.equal(response.status,404);
  const body=await response.text();
  assert.deepEqual(JSON.parse(body),{error:'no_current_report'});
  assert.doesNotMatch(body,new RegExp(id+'|2000|2001|2002|linux|amd64|android'));
 }
 let queried=false;
 const guarded={prepare(){queried=true;return {bind(){return {async first(){return good}}}}}};
 assert.equal((await handle(req('/v1/inventory/'+id),{...env,DB:guarded})).status,401);
 assert.equal(queried,false);
 const tainted={...good,state:'active',outcome:'ok',profile_ciphertext:secret,extra:[secret]};
 const ok=await handle(req('/v1/inventory/'+id,token),{...env,DB:dbRow(tainted)});
 assert.equal(ok.status,200);
 const text=await ok.text();
 assert.deepEqual(JSON.parse(text),good);
 assert.doesNotMatch(text,/leak-fixture|state|outcome|profile|extra/);
 const failing={prepare(){return {bind(){return {async first(){throw new Error('row contains '+secret)}}}}}};
 const unavailable=await handle(req('/v1/inventory/'+id,token),{...env,DB:failing});
 assert.equal(unavailable.status,503);
 const unavailableBody=await unavailable.text();
 assert.deepEqual(JSON.parse(unavailableBody),{error:'data_unavailable'});
 assert.doesNotMatch(unavailableBody,/leak-fixture/);
});
test('audit and summary responses only contain the published columns',async()=>{
 const token=await assertion();
 const view=(results)=>({prepare(){return {async all(){return {results}},bind(){return {async first(){return null}}}}}});
 const audit=await handle(req('/v1/audit',token),{...env,DB:view([
  {occurred_at_ms:0,action:'rotate',result:'failure',reason_code:'denied',event_id:9,actor_id:'2'.repeat(32),
   correlation_id:'3'.repeat(32),device_id:'1'.repeat(32),version_before:1,version_after:2,secret:'leak-fixture-audit'},
 ])});
 assert.equal(audit.status,200);
 const auditText=await audit.text();
 assert.deepEqual(JSON.parse(auditText),{results:[{occurred_at_ms:0,action:'rotate',result:'failure',reason_code:'denied'}]});
 assert.doesNotMatch(auditText,/leak-fixture|event_id|actor|correlation|device_id|version|secret/);
 const summary=await handle(req('/v1/summary',token),{...env,DB:view([
  {state:'pending',total:2,id:'1'.repeat(32),profile_ciphertext:'leak-fixture-summary',registered_ms:5,extra:[9]},
 ])});
 assert.equal(summary.status,200);
 const summaryText=await summary.text();
 assert.deepEqual(JSON.parse(summaryText),{results:[{state:'pending',total:2}]});
 assert.doesNotMatch(summaryText,/leak-fixture|profile|registered|extra|device/);
});
test('corrupted audit rows fail the whole view without partial data',async()=>{
 const token=await assertion();
 const view=(results)=>({prepare(){return {async all(){return {results}}}}});
 const good={occurred_at_ms:1000,action:'login',result:'success',reason_code:'ok'};
 for(const row of [
  {...good,occurred_at_ms:-1},
  {...good,occurred_at_ms:1.5},
  {...good,occurred_at_ms:'1000'},
  {...good,occurred_at_ms:2**53},
  {...good,occurred_at_ms:Date.now()+86400000},
  {...good,action:'execute'},
  {...good,action:'Login'},
  {...good,result:'partial'},
  {...good,reason_code:'teapot'},
  {...good,result:'success',reason_code:'denied'},
  {...good,result:'failure',reason_code:'ok'},
  {occurred_at_ms:1000,action:'login',result:'success'},
  null,
  'unexpected row',
 ]){
  const response=await handle(req('/v1/audit',token),{...env,DB:view([good,row])});
  assert.equal(response.status,503);
  const body=await response.text();
  assert.deepEqual(JSON.parse(body),{error:'data_unavailable'});
  assert.doesNotMatch(body,/1000|login|success|teapot|execute|partial|denied/);
 }
});
test('corrupted summary rows fail the whole view without partial data',async()=>{
 const token=await assertion();
 const view=(results)=>({prepare(){return {async all(){return {results}}}}});
 const good={state:'active',total:1};
 for(const row of [
  {...good,state:'online'},
  {...good,state:'ACTIVE'},
  {...good,total:-1},
  {...good,total:1.5},
  {...good,total:'1'},
  {...good,total:2**53},
  {state:'active'},
  {total:1},
  null,
  42,
 ]){
  const response=await handle(req('/v1/summary',token),{...env,DB:view([good,row])});
  assert.equal(response.status,503);
  const body=await response.text();
  assert.deepEqual(JSON.parse(body),{error:'data_unavailable'});
  assert.doesNotMatch(body,/active|online|total/);
 }
 for(const results of [[{state:'active',total:1},{state:'active',total:2}],[{state:'revoked',total:1},{state:'active',total:1},{state:'revoked',total:3}]]){
  const response=await handle(req('/v1/summary',token),{...env,DB:view(results)});
  assert.equal(response.status,503);
  assert.deepEqual(await response.json(),{error:'data_unavailable'});
 }
});
test('empty audit and summary results remain available',async()=>{
 const token=await assertion();
 const empty={prepare(){return {async all(){return {results:[]}}}}};
 for(const path of ['/v1/audit','/v1/summary']){
  const response=await handle(req(path,token),{...env,DB:empty});
  assert.equal(response.status,200);
  assert.deepEqual(await response.json(),{results:[]});
 }
});
test('audit and summary deny unauthenticated and non-owner requests before querying',async()=>{
 let queried=false;
 const guarded={prepare(){queried=true;return {async all(){return {results:[]}}}}};
 assert.equal((await handle(req('/v1/audit'),{...env,DB:guarded})).status,401);
 assert.equal((await handle(req('/v1/summary'),{...env,DB:guarded})).status,401);
 assert.equal((await handle(req('/v1/audit',await assertion({sub:'other'})),{...env,DB:guarded})).status,403);
 assert.equal((await handle(req('/v1/summary',await assertion({type:'org'})),{...env,DB:guarded})).status,403);
 assert.equal(queried,false);
});
test('stored corruption in the local database surfaces as unavailable views',async()=>{
 const token=await assertion();
 db.exec('PRAGMA ignore_check_constraints=ON');
 try { db.exec("UPDATE devices SET state='unexpected'"); }
 finally { db.exec('PRAGMA ignore_check_constraints=OFF'); }
 const summary=await handle(req('/v1/summary',token),env);
 assert.equal(summary.status,503);
 assert.deepEqual(await summary.json(),{error:'data_unavailable'});
 db.exec("UPDATE devices SET state='active'");
 const repairedSummary=await handle(req('/v1/summary',token),env);
 assert.equal(repairedSummary.status,200);
 assert.deepEqual(await repairedSummary.json(),{results:[{state:'active',total:2}]});
 db.exec('PRAGMA ignore_check_constraints=ON');
 try { db.exec("UPDATE audit_events SET result='failure'"); }
 finally { db.exec('PRAGMA ignore_check_constraints=OFF'); }
 const audit=await handle(req('/v1/audit',token),env);
 assert.equal(audit.status,503);
 assert.deepEqual(await audit.json(),{error:'data_unavailable'});
 db.exec("UPDATE audit_events SET result='success'");
 const repairedAudit=await handle(req('/v1/audit',token),env);
 assert.equal(repairedAudit.status,200);
 assert.deepEqual(await repairedAudit.json(),{results:[{occurred_at_ms:0,action:'login',result:'success',reason_code:'ok'}]});
});
