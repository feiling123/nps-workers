import assert from 'node:assert/strict';
import {test} from 'node:test';
import {accountFor,config,rejectExamples,settings,stages} from './runner.mjs';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';

test('check mode contains only dry-run and local calls',()=>{
  const steps=stages('check');
  assert.deepEqual(steps[0],['deploy','--dry-run']);
  assert.equal(steps.length,4);
  for(const [tool,...args] of steps.slice(1)){
    assert.equal(tool,'d1');
    assert.ok(args.includes('--local'));
    assert.ok(!args.includes('--remote'));
  }
  assert.throws(()=>stages('check --remote'));
  assert.throws(()=>settings('live'));
});
test('published configuration excludes fallback public URLs and unrelated bindings',()=>{
  const s=settings('check');
  const c=config(s,'/tmp');
  assert.equal(c.workers_dev,false);
  assert.equal(c.preview_urls,false);
  assert.deepEqual(c.routes,[{pattern:s.adminHost,custom_domain:true}]);
  assert.equal(c.d1_databases[0].binding,'DB');
  assert.equal(c.d1_databases.length,1);
  assert.equal(c.vars.ADMIN_HOST,s.adminHost);
  assert.deepEqual(Object.keys(c.vars).sort(),['ACCESS_AUD','ACCESS_ISSUER','ADMIN_HOST','OWNER_SUB']);
  assert.throws(()=>rejectExamples(s));
  assert.throws(()=>config({...s,adminHost:'*.domain.org'},'/tmp'));
});
test('no remote modification precedes local preflight or identity check',()=>{
  const steps=stages('publish');
  assert.deepEqual(steps.slice(0,4),stages('check'));
  assert.deepEqual(steps[4],['whoami','--json']);
  assert.deepEqual(steps[5],['d1','migrations','apply','DB','--remote','--force']);
  assert.deepEqual(steps[6],['deploy','--strict']);
});
test('unexpected options fail before invoking Wrangler',()=>{
  const runner=fileURLToPath(new URL('runner.mjs',import.meta.url));
  for(const argv of [['live'],['check','publish']]){
    const run=spawnSync(process.execPath,[runner,...argv],{encoding:'utf8'});
    assert.equal(run.status,1);
    assert.equal(run.stdout,'');
  }
});

test('unambiguous account required before remote changes',()=>{
  const id='a'.repeat(32), other='b'.repeat(32);
  const info=JSON.stringify({loggedIn:true,accounts:[{id},{id:other}]});
  assert.throws(()=>accountFor(info));
  assert.throws(()=>accountFor(info,'c'.repeat(32)));
  assert.throws(()=>accountFor('{"loggedIn":false}'));
  assert.throws(()=>accountFor('invalid-json'));
  assert.equal(accountFor(info,other),other);
  assert.equal(accountFor(JSON.stringify({loggedIn:true,accounts:[{id}]})),id);
});
