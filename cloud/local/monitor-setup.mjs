// Local lab only. Each directory issued by 'add' belongs to exactly one owner-operated device.
import {execFileSync} from 'node:child_process';
import {mkdirSync,readFileSync,writeFileSync,chmodSync,renameSync,rmSync,lstatSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {isIPv4} from 'node:net';
import {X509Certificate,randomBytes} from 'node:crypto';
import {pathToFileURL} from 'node:url';

export function endpoint(address) {
  const [host,port,...extra]=address.split(':');
  if(extra.length || !isIPv4(host) || !/^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(host)
    || !/^[1-9]\d{0,4}$/.test(port) || Number(port)>65535 || Number(port)<1024) throw Error('expected private IPv4:port (1024–65535)');
  return {host,port:Number(port)};
}
export const identity=pem=>new X509Certificate(pem).fingerprint256.replaceAll(':','').toLowerCase();
export const load=(root,file)=>readFileSync(join(root,file),'utf8');
function write(root,file,text) { writeFileSync(join(root,file),text,{flag:'wx',mode:0o600}); }
function openssl(cwd,...args) { execFileSync('openssl',args,{cwd,stdio:'ignore'}); }
function issue(root,dir,name,usage) {
  const file=ext=>join(dir,name+ext);
  openssl(dir,'req','-new','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1','-nodes',
    '-subj','/CN=Local Inventory '+name,'-keyout',file('.key'),'-out',file('.csr'));
  write(dir,'usage.cnf','basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\n'+usage+'\n');
  openssl(dir,'x509','-req','-in',file('.csr'),'-CA',join(root,'server-ca.pem'),'-CAkey',join(root,'ca.key'),
    '-set_serial','0x'+randomBytes(16).toString('hex'),'-days','90','-sha256','-extfile','usage.cnf','-out',file('.pem'));
  chmodSync(file('.key'),0o600);
  rmSync(file('.csr')); rmSync(join(dir,'usage.cnf'));
}
export function init(root,address) {
  const {host}=endpoint(address);
  mkdirSync(root,{mode:0o700});
  openssl(root,'req','-new','-x509','-newkey','ec','-pkeyopt','ec_paramgen_curve:prime256v1','-nodes','-days','365',
    '-subj','/CN=Local Inventory CA','-addext','basicConstraints=critical,CA:TRUE','-addext','keyUsage=critical,keyCertSign,cRLSign',
    '-keyout','ca.key','-out','server-ca.pem');
  chmodSync(join(root,'ca.key'),0o600);
  issue(root,root,'server','extendedKeyUsage=serverAuth\nsubjectAltName=IP:'+host);
  write(root,'address.txt',address+'\n');
  mkdirSync(join(root,'allowed'),{mode:0o700});
  mkdirSync(join(root,'revoked'),{mode:0o700});
}
export function add(root,dir) {
  const address=load(root,'address.txt').trim();
  endpoint(address);
  mkdirSync(dir,{mode:0o700});
  issue(root,dir,'device','extendedKeyUsage=clientAuth');
  write(dir,'address.txt',address+'\n');
  write(dir,'server-ca.pem',load(root,'server-ca.pem'));
  const fp=identity(load(dir,'device.pem'));
  write(root,'allowed/'+fp.slice(0,32),fp);
  return fp.slice(0,32);
}
export function revoke(root,id) {
  if(!/^[0-9a-f]{32}$/.test(id)) throw Error('invalid device ID');
  renameSync(join(root,'allowed',id), join(root,'revoked',id));
}
export function privateRoot(root) {
  const stat=lstatSync(root);
  if(!stat.isDirectory() || (stat.mode&0o077)!==0 || stat.uid!==process.getuid()) throw Error('private server directory required');
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  const [command,folder,arg,...rest]=process.argv.slice(2);
  if(!arg || !folder || rest.length) throw Error('init SERVER IP:PORT | add SERVER NEW_DEVICE_DIR | revoke SERVER ID');
  const root=resolve(folder);
  if(command!=='init') privateRoot(root);
  if(command==='init') init(root,arg);
  else if(command==='add') console.log(add(root,resolve(arg)));
  else if(command==='revoke') revoke(root,arg);
  else throw Error('unknown setup command');
}
