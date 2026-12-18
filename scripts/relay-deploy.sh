#!/bin/sh
# 一键部署中继到 Cloudflare Workers（M6）。
# 用法（在仓库根目录）：
#   sh scripts/relay-deploy.sh                        # 默认部署（自带落地页）
#   PAGE_TARGET=https://example.com sh scripts/relay-deploy.sh
#                                                     # 默认页面反代到指定域名
#   PAGE_HTML_FILE=path/index.html sh scripts/relay-deploy.sh
#                                                     # 默认页面改为指定 HTML 内容
#   ADMIN_PATH=/a1b2c3d4 RELAY_PATH=/e5f6a7b8 sh scripts/relay-deploy.sh
#                                                     # 自定义管理/中继前缀（空=默认 /admin、/relay）
# 说明：PAGE_HTML_FILE 会把 wrangler.jsonc 重写为纯 JSON（丢注释）。
# 部署完成后打印注册与两端接入说明。日志：build/pi/R11/deploy.log。
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export WRANGLER_SEND_METRICS=false
LOGDIR=build/pi/R11
mkdir -p "$LOGDIR"

command -v node >/dev/null || { echo '需要 Node.js 24+' >&2; exit 1; }
WRANGLER="$ROOT/cloud/deploy/node_modules/.bin/wrangler"
[ -x "$WRANGLER" ] || { echo '缺少 wrangler（cloud/deploy/node_modules）' >&2; exit 1; }
[ -f cloud/relay/wrangler.jsonc ] || { echo '缺少 cloud/relay/wrangler.jsonc' >&2; exit 1; }

# 按需写入页面与前缀配置（PAGE_HTML / PAGE_TARGET / ADMIN_PATH / RELAY_PATH）。
if [ -n "${PAGE_TARGET:-}" ] || [ -n "${PAGE_HTML_FILE:-}" ] || [ -n "${ADMIN_PATH:-}" ] || [ -n "${RELAY_PATH:-}" ]; then
  PAGE_TARGET="${PAGE_TARGET:-}" PAGE_HTML_FILE="${PAGE_HTML_FILE:-}" \
  ADMIN_PATH="${ADMIN_PATH:-}" RELAY_PATH="${RELAY_PATH:-}" \
  node - "$ROOT/cloud/relay/wrangler.jsonc" <<'NODE'
const fs = require('node:fs');
const path = process.argv[2];
const raw = fs.readFileSync(path, 'utf8');
const stripped = raw.split('\n').filter(line => !/^\s*\/\//.test(line)).join('\n');
const config = JSON.parse(stripped);
config.vars = config.vars || {};
if (process.env.PAGE_TARGET) {
  config.vars.PAGE_TARGET = process.env.PAGE_TARGET;
  delete config.vars.PAGE_HTML;
}
if (process.env.PAGE_HTML_FILE) {
  config.vars.PAGE_HTML = fs.readFileSync(process.env.PAGE_HTML_FILE, 'utf8');
  delete config.vars.PAGE_TARGET;
}
if (process.env.ADMIN_PATH) config.vars.ADMIN_PATH = process.env.ADMIN_PATH;
if (process.env.RELAY_PATH) config.vars.RELAY_PATH = process.env.RELAY_PATH;
fs.writeFileSync(path, JSON.stringify(config, null, 2) + '\n');
NODE
  echo '已写入页面与前缀配置（PAGE_HTML / PAGE_TARGET / ADMIN_PATH / RELAY_PATH）。'
fi

# 登录检查：未登录则引导浏览器登录。
if ! "$WRANGLER" whoami >/dev/null 2>&1; then
  echo '未登录 Cloudflare，正在打开浏览器登录（完成后会自动继续）…'
  "$WRANGLER" login
fi

echo '部署中继 Worker…'
if (
  cd cloud/relay || exit 1
  "$WRANGLER" deploy --config wrangler.jsonc
) > "$LOGDIR/deploy.log" 2>&1; then
  cat "$LOGDIR/deploy.log"
else
  status=$?
  cat "$LOGDIR/deploy.log" >&2
  exit "$status"
fi

URL=$(grep -oE 'https://[a-z0-9-]+\.[a-z0-9-]+\.workers\.dev' "$LOGDIR/deploy.log" | head -1 || true)
HOST=$(printf '%s' "$URL" | sed -E 's#https://##; s#:.*##')
if [ -z "$HOST" ]; then
  echo '未能从部署输出解析地址，请查看 build/pi/R11/deploy.log。' >&2
  exit 1
fi

KEY=$(openssl rand -hex 32)
FINGERPRINT=$(printf '%s' "$KEY" | python3 -c "import sys,hashlib; print(hashlib.sha256(bytes.fromhex(sys.stdin.read().strip())).hexdigest())")
DEVICE=$(printf '%s' "$FINGERPRINT" | cut -c1-32)

cat <<INSTRUCTIONS

部署完成：$URL
默认页面：$([ -n "${PAGE_HTML_FILE:-}" ] && echo '指定 HTML 内容' || { [ -n "${PAGE_TARGET:-}" ] && echo "反代 $PAGE_TARGET" || echo '内置落地页'; })
管理前缀：${ADMIN_PATH:-/admin}（设备列表 ${URL}${ADMIN_PATH:-/admin}/devices）
中继前缀：${RELAY_PATH:-/relay}（设备端接入 wss://${HOST}${RELAY_PATH:-/relay}）

启用一台设备（本机验证示例，密钥仅本次生成）：
  设备密钥：$KEY
  1) 注册指纹：
     curl -X POST -H 'content-type: application/json' \
       -d '{"fingerprint":"$FINGERPRINT"}' "$URL/register/$DEVICE"
  2) 在设备上运行 npc（示例，目标为本机回环时仅用于验证）：
     ./npc-relay-demo -ws "wss://${HOST}${RELAY_PATH:-/relay}" -key "$KEY" -target "127.0.0.1:<服务端口>"
  3) macOS 应用编译并启动代理（自定义前缀时改用 URL 注入）：
     RELAY_HOST="$HOST" sh macos/build.sh
     RELAY_ADMIN_URL="${URL}${ADMIN_PATH:-/admin}/" RELAY_WS_URL="wss://${HOST}${RELAY_PATH:-/relay}/" sh macos/build.sh
     打开“本机资料 → 网络代理…”，粘贴密钥、注册指纹、启动代理。
INSTRUCTIONS
