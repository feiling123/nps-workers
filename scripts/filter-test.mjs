// Exercise the embedded UI against a tiny offline DOM fixture.
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import assert from 'node:assert/strict';

const html=readFileSync(process.argv[2],'utf8');
const rows=[...html.matchAll(/<tr data-state="([^"]+)" data-mode="([^"]+)" data-group="([^"]+)" data-config="([^"]+)">(.+?)<\/tr>/g)].map(([,state,mode,group,config,body])=>{
 const [,version,name]=body.match(/data-version="([^"]+)">([^<]+)</);
 const id=body.match(/<small>([^<]+)</)[1];
 const device={textContent:name,dataset:{version}};
 const cells=[...body.matchAll(/data-label="([^"]+)">(.+?)<\/td>/g)].map(([,label,text])=>({dataset:{label},textContent:text.replace(/<[^>]+>/g,'')}));
 return {
  dataset:{state,mode,group,config},textContent:body.replace(/<[^>]+>/g,''),
  querySelector:key=>key==='.device'?device:{textContent:id},
  querySelectorAll:()=>cells
 };
});
const buttons=[...html.match(/<nav [^>]+>(.*?)<\/nav>/)[0].matchAll(/<button[^>]*>([^<]+)<\/button>/g)].map(([,textContent])=>({textContent,dataset:{},setAttribute(){}}));
const select=()=>({value:'',options:[],add(option){this.options.push(option.value)}});
const elements={
 search:{value:''},mode:select(),config:select(),group:select(),empty:{},count:{},reset:{},name:{},
 fields:{replaceChildren(){this.values=[]},append(dt,dd){this.values.push(dd.textContent)}},
 details:{showModal(){this.open=true}}
};
const document={
 getElementById:id=>elements[id],
 querySelectorAll:key=>({'#inventory tbody tr':rows,'nav button':buttons})[key],
 createElement:()=>({})
};
function Option(text,value){this.value=value}
runInNewContext(html.split('<script>')[1].split('</script>')[0],{document,Option});
const count=()=>rows.filter(r=>!r.hidden).length;
assert.equal(count(),30);
assert.equal(elements.group.options.length,3);
assert.equal(elements.config.options.length,4);
buttons.find(b=>b.textContent==='在线').onclick();
assert.equal(count(),12);
elements.mode.value='定时同步';
elements.mode.onchange();
assert.equal(count(),0);
assert.equal(elements.empty.hidden,false);
buttons[0].onclick();
elements.search.value='DEMO-02';
elements.search.oninput();
assert.equal(count(),1);
assert.equal(elements.empty.hidden,true);
rows.find(r=>!r.hidden).querySelector('.device').onclick();
assert.equal(elements.details.open,true);
assert.equal(elements.name.textContent,'家庭存储 02');
assert.deepEqual(elements.fields.values.slice(0,4),['demo-02','demo','家庭','Linux x64']);
elements.reset.onclick();
assert.equal(count(),30);
elements.group.value='家庭';
elements.group.onchange();
assert.equal(count(),10);
elements.config.value='待同步';
elements.config.onchange();
assert.equal(count(),4);
assert.equal(elements.count.textContent,'4 / 30 台设备');
rows.find(r=>!r.hidden).querySelector('.device').onclick();
assert.equal(elements.fields.values.length,9);
assert.ok(elements.fields.values.includes('待同步'));
console.log('Offline filter and device detail checks passed');

assert.equal(html.split('离线看板不显示代理状态').length-1,2);
assert.match(html,/书房电脑<.strong> · macOS/);
assert.ok(rows.some(r=>r.textContent.includes('撤销')));
assert.ok(rows.some(r=>r.textContent.includes('应用失败')));
