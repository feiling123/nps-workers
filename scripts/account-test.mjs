import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import test from 'node:test';
const fragment=readFileSync(new URL('../cmd/agent/account.html',import.meta.url),'utf8');
function fixture(){
 const nodes=new Map();
 for(const [,id] of fragment.matchAll(/id="account-([^"]+)"/g)){
  assert.ok(!nodes.has(id));
  nodes.set(id,{focus(){}});
 }
 const get=id=>nodes.get(id);
 const document={getElementById:id=>get(id.slice('account-'.length))};
 runInNewContext(fragment.split('<script>')[1].split('</script>')[0],{document});
 function click(id){
  assert.ok(!get(id).hidden,id+' should be visible');
  get(id).onclick();
 }
 return {get,click};
}
test('fictional profile, no credential forms or external calls',()=>{
 assert.match(fragment,/console\.example\.invalid/);
 assert.doesNotMatch(fragment,/<(?:input|form|iframe|link)\b|fetch\(|WebSocket|localStorage|\{\{/i);
});
test('second factor can be cancelled; local logout hides both rows',()=>{
 const {get,click}=fixture();
 assert.equal(get('state').textContent,'未登录');
 click('primary');
 assert.equal(get('computers').hidden,true);
 click('cancel');
 assert.match(get('message').textContent,/取消登录/);
 click('primary');click('primary');
 assert.equal(get('computers').hidden,false);
 assert.equal(get('other').hidden,false);
 click('logout');
 assert.equal(get('other').hidden,true);
 assert.equal(get('computers').hidden,true);
});
test('cancel at either stage, expire before approval, then retry',()=>{
 const {get,click}=fixture();
 click('primary');click('primary');
 click('revoke');click('cancel');
 click('revoke');click('primary');click('cancel');
 assert.equal(get('remote-state').textContent,'已登录');
 click('revoke');click('primary');click('expire');
 assert.equal(get('state').textContent,'已过期');
 click('primary');click('primary');
 assert.equal(get('remote-state').textContent,'已登录');
 click('revoke');click('primary');
 assert.equal(get('remote-state').textContent,'已登录');
 click('primary');
 assert.equal(get('remote-state').textContent,'已撤销');
 assert.equal(get('revoke').hidden,true);
 assert.equal(get('state').textContent,'已登录');
 click('logout');click('primary');click('primary');
 assert.equal(get('remote-state').textContent,'已撤销');
 click('reset');click('primary');click('primary');
 assert.equal(get('remote-state').textContent,'已登录');
});
