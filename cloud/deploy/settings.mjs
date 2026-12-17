export function validateSettings(input) {
  const err = (m) => { throw new Error(m); };
  if (input === null || typeof input !== 'object' || Object.getPrototypeOf(input) !== Object.prototype) {
    err('配置必须为对象');
  }
  const keys = Object.keys(input);
  if (keys.length !== 6) err('配置必须且只能包含六个指定字段');
  for (const k of ['workerName', 'databaseId', 'adminHost', 'issuer', 'audience', 'ownerSub']) {
    if (!Object.hasOwn(input,k)) err('缺少必需字段');
  }
  const out = {};
  const wn = input.workerName;
  if (typeof wn !== 'string' || !/^[a-z][a-z0-9-]*[a-z0-9]$/.test(wn) || wn.length < 3 || wn.length > 48) {
    err('Worker 名称格式无效');
  }
  out.workerName = wn;
  const db = input.databaseId;
  if (typeof db !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(db) || /^0{8}-0{4}-0{4}-0{4}-0{12}$/.test(db)) {
    err('数据库 ID 格式无效');
  }
  out.databaseId = db;
  const ah = input.adminHost;
  if (typeof ah !== 'string' || ah.length > 253 || !ah.includes('.') || !/[a-z]$/.test(ah) ||
      !ah.split('.').every(label => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label))) {
    err('管理域名格式无效');
  }
  if (ah.endsWith('.workers.dev') || ah === 'workers.dev') {
    err('管理域名不允许使用 workers.dev 或通配符');
  }
  out.adminHost = ah;
  const is = input.issuer;
  if (typeof is !== 'string' || !/^https:\/\/[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.cloudflareaccess\.com$/.test(is)) err('签发方格式无效');
  out.issuer = is;
  const au = input.audience;
  if (typeof au !== 'string' || !/^[0-9a-f]{64}$/.test(au) || /^0{64}$/.test(au)) {
    err('受众格式无效');
  }
  out.audience = au;
  const os = input.ownerSub;
  if (typeof os !== 'string' || os.length === 0 || os.length > 128 ||
      !/^[\x21-\x7e]+$/.test(os)) {
    err('所有者标识格式无效');
  }
  out.ownerSub = os;
  return out;
}

