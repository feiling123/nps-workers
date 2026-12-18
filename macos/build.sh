#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
test -s build/dashboard.html || { echo "Run make preview first" >&2; exit 1; }
grep -Fq '<html lang="zh-CN">' build/dashboard.html || { echo "Unexpected dashboard markup" >&2; exit 1; }
bundle='build/NPS Management.app'
contents="$bundle/Contents"
binary="$contents/MacOS/NPSManagement"
export CLANG_MODULE_CACHE_PATH="$PWD/build/clang-cache"

# ---------- 校验辅助（RELAY_HOST 与 URL 解析共用） ----------
# 主机名：DNS 主机名或 IPv4，另有 localhost 与 ::1。
valid_host() {
  _host="$1"
  case "$_host" in
    localhost|::1) return 0 ;;
    *[!A-Za-z0-9.-]*) return 1 ;;
    *[!0-9.]*)
      printf '%s\n' "$_host" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$' \
        || return 1
      [ "${#_host}" -le 253 ] || return 1
      ;;
    *)
      printf '%s\n' "$_host" | grep -Eq '^((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$' \
        || return 1
      ;;
  esac
}

# 端口：1..65535 的十进制数（无前导零）。
valid_port() {
  _port="$1"
  case "$_port" in
    ''|*[!0-9]*|0*) return 1 ;;
  esac
  [ "${#_port}" -le 5 ] && [ "$_port" -le 65535 ]
}

# 回环主机（与 RELAY_TLS 默认规则同口径）。
is_loopback() {
  case "$1" in 127.0.0.1|localhost|::1) return 0 ;; *) return 1 ;; esac
}

# 解析 <scheme>://<host>[:port][/path/]：scheme 仅限指定的 TLS/明文两种；host、port
# 复用上述校验；路径容忍并去除尾斜杠、须为 1..4 段 [A-Za-z0-9_-]（总长 ≤64），
# 无路径时用默认路径；明文 scheme 仅允许回环主机。结果写入 u_host/u_port/u_tls/u_path。
parse_relay_url() {
  url_value="$1"; url_label="$2"; url_tls="$3"; url_plain="$4"; url_default="$5"
  u_host=''; u_port=''; u_tls=''; u_path="$url_default"
  case "$url_value" in
    "${url_tls}"://*) u_tls=true; url_rest="${url_value#*://}" ;;
    "${url_plain}"://*) u_tls=false; url_rest="${url_value#*://}" ;;
    *) echo "RELAY_${url_label}_URL 非法（scheme 仅接受 ${url_tls}:// 或 ${url_plain}://，明文仅限回环）" >&2; exit 1 ;;
  esac
  case "$url_rest" in
    */*) url_authority="${url_rest%%/*}"; url_path="/${url_rest#*/}" ;;
    *) url_authority="$url_rest"; url_path="" ;;
  esac
  case "$url_authority" in
    \[*\]:*)
      u_host="${url_authority#\[}"; u_host="${u_host%%\]*}"
      u_port="${url_authority##*\]:}"
      ;;
    \[*\])
      u_host="${url_authority#\[}"; u_host="${u_host%%\]*}"
      ;;
    *:*)
      u_host="${url_authority%%:*}"; u_port="${url_authority#*:}"
      ;;
    *)
      u_host="$url_authority"
      ;;
  esac
  valid_host "$u_host" || { echo "RELAY_${url_label}_URL 非法（host 仅接受 DNS 主机名、IPv4、localhost、[::1]）" >&2; exit 1; }
  if [ -z "$u_port" ]; then
    if [ "$u_tls" = true ]; then u_port=443; else u_port=80; fi
  else
    valid_port "$u_port" || { echo "RELAY_${url_label}_URL 非法（port 需 1..65535 的十进制数）" >&2; exit 1; }
  fi
  if [ "$u_tls" = false ] && ! is_loopback "$u_host"; then
    echo "RELAY_${url_label}_URL 非法（非回环主机禁止明文 scheme）" >&2; exit 1
  fi
  while [ -n "$url_path" ] && [ "${url_path%/}" != "$url_path" ]; do
    url_path="${url_path%/}"
  done
  if [ -n "$url_path" ]; then
    printf '%s\n' "$url_path" | grep -Eq '^(/[A-Za-z0-9_-]{1,32}){1,4}$' \
      && [ "${#url_path}" -le 64 ] \
      || { echo "RELAY_${url_label}_URL 路径非法（1..4 段 [A-Za-z0-9_-]、总长 ≤64、无尾斜杠）" >&2; exit 1; }
    u_path="$url_path"
  fi
}

# 中继与管理地址可在编译时指定（R12F：均可选、独立覆盖、向后兼容 RELAY_HOST）：
#   RELAY_HOST=nps-relay.xxx.workers.dev sh macos/build.sh
#   RELAY_ADMIN_URL=https://www.test.com/adminpath/ sh macos/build.sh   （⌘D 管理族）
#   RELAY_WS_URL=wss://www.test.com/api/ sh macos/build.sh              （⌘P 代理与中继族）
# 未设置者沿用 RELAY_HOST/RELAY_PORT/RELAY_TLS 派生，路径默认 admin=/admin、ws=/relay。
# 回环地址默认明文，其余默认 TLS；也可显式 RELAY_TLS=true|false。
RELAY_HOST="${RELAY_HOST:-127.0.0.1}"
RELAY_PORT="${RELAY_PORT:-443}"
if [ -z "${RELAY_TLS:-}" ]; then
  case "$RELAY_HOST" in 127.0.0.1|localhost|::1) RELAY_TLS=false ;; *) RELAY_TLS=true ;; esac
fi

# 严格校验中继参数（复用 valid_host/valid_port）：RELAY_HOST 仅接受 DNS 主机名或 IPv4
# （另有 localhost、::1）；RELAY_PORT 为 1..65535 的十进制数；RELAY_TLS 仅 true/false
# 且非回环禁止 false。校验失败立即退出（在此之前不写任何文件），防止非法内容进入生成的 Swift 源。
valid_host "$RELAY_HOST" || { echo "RELAY_HOST 非法（仅接受 DNS 主机名、IPv4、localhost、::1）" >&2; exit 1; }
valid_port "$RELAY_PORT" || { echo "RELAY_PORT 非法（需 1..65535 的十进制数）" >&2; exit 1; }
case "$RELAY_TLS" in
  true|false) ;;
  *) echo "RELAY_TLS 非法（仅接受 true/false）" >&2; exit 1 ;;
esac
if [ "$RELAY_TLS" = false ]; then
  is_loopback "$RELAY_HOST" || { echo "非回环 RELAY_HOST 禁止 RELAY_TLS=false" >&2; exit 1; }
fi

# 四元组派生：URL 变量设置者覆盖对应族，未设置者按 RELAY_HOST 派生默认路径。
admin_host="$RELAY_HOST"; admin_port="$RELAY_PORT"; admin_tls="$RELAY_TLS"; admin_path="/admin"
ws_host="$RELAY_HOST"; ws_port="$RELAY_PORT"; ws_tls="$RELAY_TLS"; ws_path="/relay"
if [ -n "${RELAY_ADMIN_URL:-}" ]; then
  parse_relay_url "$RELAY_ADMIN_URL" ADMIN https http "/admin"
  admin_host="$u_host"; admin_port="$u_port"; admin_tls="$u_tls"; admin_path="$u_path"
fi
if [ -n "${RELAY_WS_URL:-}" ]; then
  parse_relay_url "$RELAY_WS_URL" WS wss ws "/relay"
  ws_host="$u_host"; ws_port="$u_port"; ws_tls="$u_tls"; ws_path="$u_path"
fi

mkdir -p build/relay-config
cat > build/relay-config/RelayConfig.swift <<SWIFT
/// 由 macos/build.sh 依据 RELAY_ADMIN_URL/RELAY_WS_URL 或 RELAY_HOST 派生的注入值。
/// 路径自定义是防扫描的混淆层，鉴权仍由 ADMIN_KEY 与 HMAC 挑战应答承担。
enum RelayConfig {
    static let adminHost = "$admin_host"
    static let adminPort: UInt16 = $admin_port
    static let adminTLS = $admin_tls
    static let adminPath = "$admin_path"
    static let wsHost = "$ws_host"
    static let wsPort: UInt16 = $ws_port
    static let wsTLS = $ws_tls
    static let wsPath = "$ws_path"
}
SWIFT

printf '管理端点：%s:%s%s（TLS=%s）\n' "$admin_host" "$admin_port" "$admin_path" "$admin_tls"
printf '中继端点：%s:%s%s（TLS=%s）\n' "$ws_host" "$ws_port" "$ws_path" "$ws_tls"

mkdir -p "$contents/MacOS" "$contents/Resources" build/swift-cache "$CLANG_MODULE_CACHE_PATH"
plutil -lint macos/Info.plist
xcrun swiftc -parse-as-library -O -target "$(uname -m)-apple-macosx13.0" \
  -module-cache-path "$PWD/build/swift-cache" build/relay-config/RelayConfig.swift macos/Main.swift macos/AdminSnapshot.swift macos/AdminAudit.swift macos/AdminClient.swift macos/AdminWindow.swift macos/Recovery.swift macos/ToolExport.swift macos/Asset.swift macos/AssetImport.swift macos/SignedInventory.swift macos/LocalCapture.swift macos/CaptureWindow.swift macos/StatusSnapshot.swift macos/StatusView.swift macos/Presence.swift macos/PresenceFilter.swift macos/PresenceWindow.swift macos/NotesStore.swift macos/ArchiveUI.swift macos/Editor.swift macos/ProxyHandshake.swift macos/ProxySession.swift macos/ProxyLoopback.swift macos/RelayClient.swift macos/RelaySocket.swift macos/ProxyList.swift macos/ProxyWindow.swift -o "$binary"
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
