#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/swift-cache
xcrun swiftc -parse-as-library -module-cache-path "$PWD/build/swift-cache" macos/Asset.swift macos/NotesStore.swift macos/tests/StoreTests.swift -o build/store-tests
build/store-tests
