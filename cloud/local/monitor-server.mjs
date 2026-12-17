import {Miniflare} from 'miniflare';
import {createServer} from 'node:https';
import {readFileSync,existsSync} from 'node:fs';
import {randomBytes} from 'node:crypto';
import {join,resolve} from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {load,endpoint,identity,privateRoot} from './monitor-setup.mjs';

const schema='CREATE TABLE IF NOT EXISTS presence(device_id TEXT PRIMARY KEY,platform TEXT NOT NULL,architecture TEXT NOT NULL,last_seen_ms INTEGER NOT NULL,samples INTEGER NOT NULL) STRICT';
export async function start(root, {temporaryLoopback = false} = {}) {
  privateRoot(root);
  const address=endpoint(load(root,'address.txt').trim());
  if (temporaryLoopback && address.host !== '127.0.0.1') throw Error('loopback only');
  const key=randomBytes(32).toString('hex');
  const body=readFileSync(new URL('./presence-worker.mjs',import.meta.url),'utf8');
  const mf=new Miniflare({
    host:'127.0.0.1',port:0,compatibilityDate:'2025-10-01',
    modules:[
      {type:'ESModule',path:'gate.mjs',contents:`
        import worker from './presence-worker.mjs';
        export default {fetch(req,env) {
          if(req.headers.get('x-local')!==env.LOCAL) return new Response(null,{status:403});
          return worker.fetch(req,env);
        }}`},
      {type:'ESModule',path:'presence-worker.mjs',contents:body}
    ],bindings:{LOCAL:key},d1Databases:['DB'],d1Persist:join(root,'d1'),
    outboundService:()=>new Response(null,{status:403})
  });
  const dispatch=(path,opts={})=>mf.dispatchFetch('https://local.invalid'+path,
    {...opts,headers:{'x-local':key,'content-type':'application/json'}});
  let server;
  try {
    const db=await mf.getD1Database('DB');
    await db.prepare(schema).run();
    const pending=new Set(), next=new Map();
    const receive=async req=>{
      if(req.method!=='POST'||req.url!=='/presence') return 404;
      const fp=identity(req.socket.getPeerCertificate().raw),id=fp.slice(0,32);
      if(!existsSync(join(root,'allowed',id))||load(root,'allowed/'+id)!==fp) return 403;
      if(req.headers['content-type']!=='application/json' || req.headers['transfer-encoding'] ||
         !/^[1-9]\d{0,2}$/.test(req.headers['content-length']??'') || Number(req.headers['content-length'])>160) return 400;
      if(pending.has(id) || Date.now()<(next.get(id)??0)) return 429;
      pending.add(id);
      try {
        let raw='';
        for await(const bytes of req) raw+=bytes;
        let data;
        try { data=JSON.parse(raw); } catch { return 400; }
        if(!data||Object.keys(data).sort().join(',')!=='architecture,platform'
           ||!['darwin','linux','windows'].includes(data.platform)||!['arm64','amd64'].includes(data.architecture)) return 400;
        if(!existsSync(join(root,'allowed',id))) return 403;
        const res=await dispatch('/observe',{method:'POST',body:JSON.stringify({device_id:id,...data})});
        if(res.status===204) next.set(id,Date.now()+3000);
        await res.body?.cancel();
        return res.status;
      } finally {pending.delete(id);}
    };
    server=createServer({
      key:load(root,'server.key'),cert:load(root,'server.pem'),ca:load(root,'server-ca.pem'),
      minVersion:'TLSv1.3',requestCert:true,rejectUnauthorized:true,
      maxHeaderSize:4096,requestTimeout:5000,headersTimeout:4000,handshakeTimeout:4000
    },async(req,res)=>{
      let status;
      try {status=await receive(req);} catch {status=503;}
      res.writeHead(status,{'Cache-Control':'no-store','Connection':'close'}).end();
    });
    server.maxConnections=64;
    server.setTimeout(6000,socket=>socket.destroy());
    server.listen(temporaryLoopback ? 0 : address.port,address.host);
    await once(server,'listening');
    return {
      port: server.address().port,
      async list(){
        const res=await dispatch('/list');
        if(!res.ok) throw Error('local monitor unavailable');
        const data=await res.json();
        data.devices=data.devices.filter(d=>/^[0-9a-f]{32}$/.test(d.device_id)&&existsSync(join(root,'allowed',d.device_id)));
        return data;
      },
      async close(){const done=once(server,'close');server.close();server.closeAllConnections();await done;await mf.dispose();}
    };
  } catch(error) { server?.close(); await mf.dispose(); throw error; }
}

export const app=fileURLToPath(new URL('../../build/NPS Management.app/Contents/MacOS/NPSManagement',import.meta.url));
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  if(process.argv.length!==3) throw Error('expected private server directory');
  const root=resolve(process.argv[2]);
  const monitor=await start(root);
  const view=spawn(app,['--presence'],{stdio:['pipe','inherit','inherit']});
  const stop=()=>view.stdin.end();
  view.stdin.on('error',()=>{});
  process.once('SIGINT',()=>view.kill());
  process.once('SIGTERM',()=>view.kill());
  let busy=false;
  const refresh=async()=>{
    if(busy||view.stdin.destroyed||view.stdin.writableNeedDrain)return;
    busy=true;
    try {view.stdin.write(JSON.stringify(await monitor.list())+'\n');}
    catch {if(!view.stdin.destroyed)view.stdin.write('null\n');}
    finally {busy=false;}
  };
  const loop=setInterval(refresh,1000);
  try {console.log('Local monitoring:',load(root,'address.txt').trim());await refresh();await once(view,'close');}
  finally {clearInterval(loop);stop();await monitor.close();}
}
