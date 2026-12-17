#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
test -s build/dashboard.html || { echo "Run make preview first" >&2; exit 1; }
grep -Fq '<html lang="zh-CN">' build/dashboard.html || { echo "Unexpected dashboard markup" >&2; exit 1; }
bundle='build/NPS Management.app'
contents="$bundle/Contents"
binary="$contents/MacOS/NPSManagement"
export CLANG_MODULE_CACHE_PATH="$PWD/build/clang-cache"

# 中继地址可在编译时指定：RELAY_HOST=nps-relay.xxx.workers.dev sh macos/build.sh
# 回环地址默认明文，其余默认 TLS；也可显式 RELAY_TLS=true|false。
RELAY_HOST="${RELAY_HOST:-127.0.0.1}"
RELAY_PORT="${RELAY_PORT:-443}"
if [ -z "${RELAY_TLS:-}" ]; then
  case "$RELAY_HOST" in 127.0.0.1|localhost|::1) RELAY_TLS=false ;; *) RELAY_TLS=true ;; esac
fi

# 严格校验中继参数：RELAY_HOST 仅接受 DNS 主机名或 IPv4（另有 localhost、::1），
# RELAY_PORT 为 1..65535 的十进制数，RELAY_TLS 仅 true/false 且非回环禁止 false。
# 校验失败立即退出（在此之前不写任何文件），防止非法内容进入生成的 Swift 源。
case "$RELAY_HOST" in
  localhost|::1) ;;
  *[!A-Za-z0-9.-]*) echo "RELAY_HOST 非法（仅接受 DNS 主机名、IPv4、localhost、::1）" >&2; exit 1 ;;
  *[!0-9.]*)
    printf '%s\n' "$RELAY_HOST" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$' \
      && [ "${#RELAY_HOST}" -le 253 ] \
      || { echo "RELAY_HOST 非法（仅接受 DNS 主机名、IPv4、localhost、::1）" >&2; exit 1; }
    ;;
  *)
    printf '%s\n' "$RELAY_HOST" | grep -Eq '^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$' \
      || { echo "RELAY_HOST 非法（仅接受 DNS 主机名、IPv4、localhost、::1）" >&2; exit 1; }
    ;;
esac
case "$RELAY_PORT" in
  ''|*[!0-9]*|0*) echo "RELAY_PORT 非法（需 1..65535 的十进制数）" >&2; exit 1 ;;
esac
if [ "${#RELAY_PORT}" -gt 5 ] || [ "$RELAY_PORT" -gt 65535 ]; then
  echo "RELAY_PORT 非法（需 1..65535 的十进制数）" >&2
  exit 1
fi
case "$RELAY_TLS" in
  true|false) ;;
  *) echo "RELAY_TLS 非法（仅接受 true/false）" >&2; exit 1 ;;
esac
if [ "$RELAY_TLS" = false ]; then
  case "$RELAY_HOST" in
    127.0.0.1|localhost|::1) ;;
    *) echo "非回环 RELAY_HOST 禁止 RELAY_TLS=false" >&2; exit 1 ;;
  esac
fi

mkdir -p build/relay-config
cat > build/relay-config/RelayConfig.swift <<SWIFT
/// 由 macos/build.sh 依据 RELAY_HOST/RELAY_PORT/RELAY_TLS 生成的默认中继地址。
enum RelayConfig {
    static let host = "$RELAY_HOST"
    static let port: UInt16 = $RELAY_PORT
    static let tls = $RELAY_TLS
}
SWIFT

printf '中继地址：%s:%s（TLS=%s）\n' "$RELAY_HOST" "$RELAY_PORT" "$RELAY_TLS"

mkdir -p "$contents/MacOS" "$contents/Resources" build/swift-cache "$CLANG_MODULE_CACHE_PATH"
plutil -lint macos/Info.plist
xcrun swiftc -parse-as-library -O -target "$(uname -m)-apple-macosx13.0" \
  -module-cache-path "$PWD/build/swift-cache" build/relay-config/RelayConfig.swift macos/Main.swift macos/AdminSnapshot.swift macos/AdminAudit.swift macos/AdminClient.swift macos/AdminWindow.swift macos/Recovery.swift macos/ToolExport.swift macos/Asset.swift macos/AssetImport.swift macos/SignedInventory.swift macos/LocalCapture.swift macos/CaptureWindow.swift macos/StatusSnapshot.swift macos/StatusView.swift macos/Presence.swift macos/PresenceFilter.swift macos/PresenceWindow.swift macos/NotesStore.swift macos/ArchiveUI.swift macos/Editor.swift macos/ProxyHandshake.swift macos/ProxySession.swift macos/ProxyLoopback.swift macos/RelayClient.swift macos/RelaySocket.swift macos/ProxyWindow.swift -o "$binary"
cp macos/Info.plist "$contents/Info.plist"
cp build/dashboard.html "$contents/Resources/dashboard.html"
python3 -B scripts/inventory-build.py
tools="$contents/Resources/OfflineTools"
mkdir -p "$tools"
cp build/inventory-tools/manifest.json "$tools/"
for target in darwin-arm64 darwin-amd64 linux-arm64 linux-amd64; do
    install -m 644 "build/inventory-tools/inventory-$target" "$tools/inventory-$target.bin"
done
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict --verbose "$bundle"
plutil -lint "$contents/Info.plist"
cmp build/dashboard.html "$contents/Resources/dashboard.html"
file "$binary"
