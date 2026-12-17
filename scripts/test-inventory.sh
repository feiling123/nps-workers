#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
test "$(uname -m)" = arm64 && arch=arm64 || arch=amd64
tool="build/inventory-tools/inventory-darwin-$arch"
tmpdir=$(mktemp -d "$PWD/build/inventory-check.XXXXXXXX")
trap 'rm -rf "$tmpdir"' EXIT
mark=$("$tool" init "$tmpdir/key")
"$tool" export "$tmpdir/key" > "$tmpdir/first.json"
xcrun swiftc -parse-as-library -module-cache-path "$PWD/build/swift-cache" macos/StatusSnapshot.swift macos/SignedInventory.swift macos/tests/SignedInventoryTests.swift -o build/signature-tests
build/signature-tests
"$tool" export "$tmpdir/key" > "$tmpdir/second.json"
xcrun swiftc -parse-as-library -module-cache-path "$PWD/build/swift-cache" macos/StatusSnapshot.swift macos/SignedInventory.swift macos/Asset.swift macos/AssetImport.swift macos/Recovery.swift macos/NotesStore.swift macos/tests/AssetTests.swift -o build/asset-tests
build/asset-tests "$tmpdir" "$mark"
