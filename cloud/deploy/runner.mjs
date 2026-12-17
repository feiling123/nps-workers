import {readFileSync,writeFileSync,mkdirSync,mkdtempSync,rmSync,existsSync} from 'node:fs';
import {spawnSync} from 'node:child_process';
import {createInterface} from 'node:readline/promises';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {resolve,relative,join} from 'node:path';
import {validateSettings} from './settings.mjs';

const home=fileURLToPath(new URL('.',import.meta.url));
const root=resolve(home,'../..');
const worker=join(root,'cloud/worker');
const out=join(root,'build');
const wrangler=join(home,'node_modules/.bin/wrangler');

export function settings(mode) {
  if(!['check','publish'].includes(mode)) throw Error('未知操作');
  const name=mode==='publish'?'settings.local.json':'example.json';
  let data;
  try {data=JSON.parse(readFileSync(join(home,name),'utf8'));}
  catch {throw Error('请检查 cloud/deploy/'+name+' 是否存在且符合 JSON 格式。');}
  return validateSettings(data);
}
export function rejectExamples(s) {
  const example=settings('check');
  for(const k of ['databaseId','ownerSub','issuer','audience']) {
    if(s[k]===example[k]) throw Error('发布配置仍然包含示例值。');
  }
  if(/(^|\.)(invalid|localhost|local|test|example|example\.(com|net|org))$/.test(s.adminHost)){
    throw Error('管理域名不能是预留地址。');
  }
}
export function config(s,dir) {
  validateSettings(s);
  return {
    name:s.workerName, main:relative(dir,join(worker,'index.ts')), compatibility_date:'2025-10-01',
    workers_dev:false, preview_urls:false,
    routes:[{pattern:s.adminHost,custom_domain:true}],
    vars:{ADMIN_HOST:s.adminHost,ACCESS_ISSUER:s.issuer,ACCESS_AUD:s.audience,OWNER_SUB:s.ownerSub},
    d1_databases:[{binding:'DB',database_id:s.databaseId,migrations_dir:relative(dir,join(root,'cloud/migrations'))}]
  };
}
export function stages(mode) {
  if(!['check','publish'].includes(mode)) throw Error('未知操作');
  const local=[['deploy','--dry-run'],['d1','migrations','apply','DB','--local','--force'],
    ['d1','migrations','apply','DB','--local','--force'],
    ['d1','execute','DB','--local','--command','SELECT COUNT(*) AS total FROM inventory_status','--json']];
  return mode==='check'?local:[...local,['whoami','--json'],['d1','migrations','apply','DB','--remote','--force'],['deploy','--strict']];
}
function run(binary,args,cwd,step){
  const result=spawnSync(binary,args,{cwd,encoding:'utf8',stdio:['ignore','pipe','pipe'],timeout:180000,
    env:{...process.env,WRANGLER_LOG_PATH:join(out,'wrangler-logs'),WRANGLER_SEND_METRICS:'false',
         CLOUDFLARE_LOAD_DEV_VARS_FROM_DOT_ENV:'false',CI:'true'}});
  if(result.status!==0){
    const code=(result.stderr+result.stdout).match(/\b(EPERM|EACCES|ENOENT|ENOTFOUND|ETIMEDOUT|ECONNRESET)\b/)?.[1];
    // Never print Wrangler configuration, identity or raw account output.
    throw Error(step+' 失败'+(code?' ('+code+')':'')+'。'+(step==='CLI 登录检查'?'请先自行完成官方 Wrangler 登录。':'请在本机查看 build/wrangler-logs 或运行对应测试。'));
  }
  return result.stdout;
}
export function accountFor(output,selected){
  let info;
  try{info=JSON.parse(output);}catch{throw Error('无法确认 Wrangler 登录状态。');}
  if(info?.loggedIn!==true || !Array.isArray(info.accounts)) throw Error('无法确认 Cloudflare 账户。');
  const candidates=info.accounts.filter(a=>!selected||a.id===selected);
  if(candidates.length!==1 || !/^[a-f0-9]{32}$/.test(candidates[0].id)){
    throw Error('请通过 CLOUDFLARE_ACCOUNT_ID 指定一个已登录的目标账户。');
  }
  return candidates[0].id;
}
async function confirm(s,accountID){
  if(!process.stdin.isTTY || !process.stdout.isTTY) throw Error('发布必须在交互式终端确认。');
  const rl=createInterface({input:process.stdin,output:process.stdout});
  try {
    console.log('即将向已登录的 Cloudflare 账户应用 D1 迁移，并发布只读管理 Worker。');
    console.log('账户尾号',accountID.slice(-6),'Worker',s.workerName,'自定义域名',s.adminHost,'D1 尾号',s.databaseId.slice(-6));
    console.log('只使用专用测试库和已配置 Access 的专用域名。发布会修改远程数据库、Worker 及域名绑定。');
    return (await rl.question('输入上方完整管理域名以发布，直接回车取消 > '))===s.adminHost;
  } finally {rl.close();}
}
export async function main(mode) {
  const s=settings(mode);
  if(mode==='publish') rejectExamples(s);
  if(!existsSync(wrangler)||!existsSync(join(worker,'node_modules/.bin/tsc'))) throw Error('缺少锁定依赖，请使用项目根目录的 .command 入口。');
  mkdirSync(out,{recursive:true});
  const dir=mkdtempSync(join(out,'admin-check-'));
  const filename=join(dir,'wrangler.json');
  const labels=['Worker 离线打包','临时 D1 首次迁移','临时 D1 重复迁移','临时 D1 只读查询','CLI 登录检查','远程 D1 迁移','发布只读 Worker'];
  let migrated=false;
  let accountID;
  try {
    writeFileSync(filename,JSON.stringify(config(s,dir)),{mode:0o600});
    run(join(worker,'node_modules/.bin/tsc'),[],worker,'Worker 类型检查');
    run(process.execPath,['--test','test/worker.test.mjs'],worker,'Worker 本地测试');
    console.log('✓ Worker 类型检查及只读接口测试');
    for (const [i,step] of stages(mode).entries()) {
      if(i===5 && !(await confirm(s,accountID))) {console.log('已取消，未修改云端。');return;}
      const args=[...step,'--config',filename];
      if(i>0&&i<=3) args.push('--persist-to',join(dir,'d1'));
      const output=run(wrangler,args,dir,labels[i]);
      if(i===3 && JSON.parse(output)?.[0]?.results?.[0]?.total!==0) throw Error('临时 D1 空库查询未通过。');
      if(i===4) {
        accountID=accountFor(output,process.env.CLOUDFLARE_ACCOUNT_ID);
        writeFileSync(filename,JSON.stringify({...config(s,dir),account_id:accountID}),{mode:0o600});
      }
      if(i===5) migrated=true;
      console.log('✓ '+labels[i]);
    }
    console.log(mode==='check'?'本地检查通过，未登录、未发布、未修改远程资源。':'已提交部署。仍需使用已授权的 Cloudflare Access 账户验证 /v1/me 和 /v1/summary。');
  }catch(err){
    if(migrated) console.error('D1 迁移已执行，请核对远程状态。不会自动删除远程数据。');
    throw err;
  } finally {
    rmSync(dir,{recursive:true,force:true});
  }
}
if(process.argv[1] && pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
  try {
    if(process.argv.length>3) throw Error('仅支持单个 check 或 publish 参数。');
    await main(process.argv[2]??'check');
  }catch(error){ console.error(error.message); process.exitCode=1; }
}
