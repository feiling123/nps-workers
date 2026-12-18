#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# R12H：主窗口为原生管理端，不再校验或嵌入 dashboard.html 离线快照。
bundle='build/NPS Management.app'
contents="$bundle/Contents"
binary="$contents/MacOS/NPSManagement"
export CLANG_MODULE_CACHE_PATH="$PWD/build/clang-cache"

# Worker 地址、路径和凭证仅由运行中的设置窗口提供。
mkdir -p "$contents/MacOS" "$contents/Resources" build/swift-cache "$CLANG_MODULE_CACHE_PATH"
plutil -lint macos/Info.plist
# R12K：本机离线功能删除——编译清单仅保留管理、代理与钥匙串链路。
xcrun swiftc -parse-as-library -O -target "$(uname -m)-apple-macosx13.0" \
  -module-cache-path "$PWD/build/swift-cache" macos/AppSettings.swift macos/SettingsWindow.swift macos/Main.swift macos/AdminSnapshot.swift macos/AdminAudit.swift macos/AdminClient.swift macos/AdminWindow.swift macos/KeychainStore.swift macos/ProxyHandshake.swift macos/ProxySession.swift macos/ProxyLoopback.swift macos/RelayClient.swift macos/RelaySocket.swift macos/ProxyList.swift macos/ProxyWindow.swift -o "$binary"
cp macos/Info.plist "$contents/Info.plist"
cp macos/AppIcon.icns "$contents/Resources/AppIcon.icns"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict --verbose "$bundle"
plutil -lint "$contents/Info.plist"
file "$binary"
