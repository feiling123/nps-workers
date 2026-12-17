#!/bin/sh
# 真实 Cloudflare 端到端验证（M6）：部署后用一条命令复测全链路。
# 用法：sh scripts/cloud-e2e.sh <workers.dev 域名> [中继路径前缀]
#   例如：sh scripts/cloud-e2e.sh nps-relay.xxx.workers.dev
#         sh scripts/cloud-e2e.sh nps-relay.xxx.workers.dev /api
# 中继路径前缀默认空（→ /relay），须与服务端 RELAY_PATH 一致，且满足
#   ^/[A-Za-z0-9_-]{1,32}(/[A-Za-z0-9_-]{1,32}){0,3}$（总长≤64，无尾斜杠）。
#   注册仍固定 /register，不受前缀影响；npc 以 wss://域名<前缀> 接入，
#   macOS 端测试件同前缀。
# 流程：构建本机测试件 → 生成本次密钥 → 注册指纹 → 本地 npc(wss) 接入
#   → macOS 端 SOCKS5/HTTP 全链路回环（150KB 跨帧）→ 输出结果。
# 仅访问命令行指定的中继域名与本机回环地址。日志与产物在 build/cloud-e2e/。
# 本脚本取代旧 build/pi/mac/run-e2e-cloud.sh（build/ 不入 git，GitHub 上不可用）。
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
LOGDIR=build/cloud-e2e
mkdir -p "$LOGDIR" build/swift-cache
export CLANG_MODULE_CACHE_PATH="$ROOT/build/clang-cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH"

HOST="${1:-${CLOUDFLARE_RELAY_HOST:-}}"
[ -n "$HOST" ] || { echo '用法：sh scripts/cloud-e2e.sh <workers.dev 域名> [中继路径前缀]' >&2; exit 2; }
case "$HOST" in https://*) HOST="${HOST#https://}" ;; esac
HOST="${HOST%%/*}"
case "$HOST" in
  localhost|127.0.0.1|::1) echo '本脚本用于真实云端域名；本地联调用 build/pi/mac/run-e2e.sh' >&2; exit 2 ;;
esac

RELAY_PATH="${2:-${CLOUDFLARE_RELAY_PATH:-}}"
if [ -z "$RELAY_PATH" ]; then
  RELAY_PATH="/relay"
else
  printf '%s\n' "$RELAY_PATH" | grep -Eq '^/[A-Za-z0-9_-]{1,32}(/[A-Za-z0-9_-]{1,32}){0,3}$' \
    && [ "${#RELAY_PATH}" -le 64 ] \
    || { echo "中继路径前缀非法：${RELAY_PATH}（须 /段[//段…]≤4 段，字符限 A-Za-z0-9_-，总长≤64，无尾斜杠）" >&2; exit 2; }
fi

echo "0/3 构建本机测试件（npc + macOS E2E）…"
GOPROXY=off go build -trimpath -o "$LOGDIR/npc-relay-demo" ./npc/relaydemo
xcrun swiftc -parse-as-library -O -module-cache-path "$ROOT/build/swift-cache" \
  macos/ProxyHandshake.swift macos/ProxySession.swift macos/ProxyLoopback.swift \
  macos/RelayClient.swift macos/RelaySocket.swift macos/tests/RelayEndToEndTests.swift \
  -o "$LOGDIR/relay-e2e-tests"

ECHO_PORT=$(python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1',0)); print(s.getsockname()[1]); s.close()")
KEY=$(openssl rand -hex 32)
FINGERPRINT=$(printf '%s' "$KEY" | python3 -c "import sys,hashlib; print(hashlib.sha256(bytes.fromhex(sys.stdin.read().strip())).hexdigest())")
DEVICE=$(printf '%s' "$FINGERPRINT" | cut -c1-32)
echo "host=${HOST} relay_path=${RELAY_PATH} device=${DEVICE}" | tee "$LOGDIR/e2e-cloud.env"

NPC_PID=""
cleanup() { [ -n "$NPC_PID" ] && kill "$NPC_PID" 2>/dev/null || true; }
trap cleanup EXIT INT TERM

echo "1/3 注册设备指纹…"
HTTP_CODE=$(curl -s -m 30 -o /dev/null -w '%{http_code}' -X POST \
    -H 'content-type: application/json' \
    -d "{\"fingerprint\":\"$FINGERPRINT\"}" \
    "https://$HOST/register/$DEVICE")
if [ "$HTTP_CODE" = "403" ]; then
  echo "注册返回 403：该中继已启用管理模式（ADMIN_KEY），旧版指纹注册关闭。"
  echo "请改用 macOS 应用 ⌘D 管理窗口创建设备后，再手动运行后续步骤；或对未设 ADMIN_KEY 的部署运行本脚本。"
  exit 1
fi
[ "$HTTP_CODE" = "204" ] || { echo "注册失败 http=${HTTP_CODE}（部署地址是否正确？）"; exit 1; }

echo "2/3 本地 npc 以 wss 接入（中继路径 ${RELAY_PATH}）…"
"$LOGDIR/npc-relay-demo" -ws "wss://${HOST}${RELAY_PATH}" -key "$KEY" -target "127.0.0.1:${ECHO_PORT}" > "$LOGDIR/npc-cloud.log" 2>&1 &
NPC_PID=$!
for _ in $(seq 1 100); do
    grep -q "^ready$" "$LOGDIR/npc-cloud.log" 2>/dev/null && break
    sleep 0.3
done
grep -q "^ready$" "$LOGDIR/npc-cloud.log" || { echo "npc 接入失败："; cat "$LOGDIR/npc-cloud.log"; exit 1; }

echo "3/3 macOS 端全链路验证…"
"$LOGDIR/relay-e2e-tests" "$HOST" 443 1 "$ECHO_PORT" "$KEY" "$DEVICE" "$RELAY_PATH"
echo "cloud e2e exit=$?"
