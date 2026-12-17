#!/bin/sh
# 跨平台编译零配置 npc 客户端（R12）。
# 用法：sh scripts/build-npc.sh <平台> <wss地址> <设备密钥64hex>
#   平台：darwin-arm64 darwin-amd64 linux-amd64 linux-arm64
#         windows-amd64 windows-arm64
# 产物：build/npc/<平台>/npc[.exe]——-ws/-key 已注入可免传，静默连接；
#   -target 必填（无默认值）。
# 示例：
#   sh scripts/build-npc.sh windows-amd64 wss://nps-relay.xxx.workers.dev <key>
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PLATFORM="${1:?用法：sh scripts/build-npc.sh <平台> <wss地址> <设备密钥>}"
URL="${2:?缺少 wss 地址}"
KEY="${3:?缺少设备密钥（64 位十六进制）}"
case "$KEY" in *[!0-9a-f]*) echo '密钥应为 64 位小写十六进制' >&2; exit 2 ;; esac
[ "${#KEY}" -eq 64 ] || { echo '密钥应为 64 位十六进制' >&2; exit 2; }

case "$PLATFORM" in
  darwin-arm64)  GOOS=darwin;  GOARCH=arm64; EXT="" ;;
  darwin-amd64)  GOOS=darwin;  GOARCH=amd64; EXT="" ;;
  linux-amd64)   GOOS=linux;   GOARCH=amd64; EXT="" ;;
  linux-arm64)   GOOS=linux;   GOARCH=arm64; EXT="" ;;
  windows-amd64) GOOS=windows; GOARCH=amd64; EXT=".exe" ;;
  windows-arm64) GOOS=windows; GOARCH=arm64; EXT=".exe" ;;
  *) echo "不支持的平台：$PLATFORM" >&2; exit 2 ;;
esac

OUT="build/npc/$PLATFORM"
mkdir -p "$OUT"
CGO_ENABLED=0 GOOS="$GOOS" GOARCH="$GOARCH" \
  GOCACHE="$ROOT/build/pi/mac/npc-gocache" GOPROXY=off \
  go build -trimpath -ldflags "-s -w -X main.injectedURL=$URL -X main.injectedKey=$KEY" \
  -o "$OUT/npc$EXT" ./npc/relaydemo

echo "已生成 $OUT/npc${EXT}（${GOOS}/${GOARCH}，-ws/-key 已注入，静默连接 ${URL}）"
echo "运行示例：./npc${EXT} -target 127.0.0.1:8080（-target 必填，无默认值）"
