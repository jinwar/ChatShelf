#!/bin/bash
set -eu
cd "$(dirname "$0")"
source ./zstd.sh
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ChatShelfTests.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
sed '/^@main struct ChatShelf/,$d' ChatShelf.swift > "$scratch/Model.swift"
swiftc -target arm64-apple-macosx14.0 -module-cache-path "${TMPDIR:-/tmp}/ChatShelfModules" -parse-as-library -import-objc-header "$ZSTD_PREFIX/include/zstd.h" "$scratch/Model.swift" Observer.swift Sync.swift NativeTitles.swift Tests/SyncTests.swift "$ZSTD_PREFIX/lib/libzstd.a" -o "$scratch/tests"
"$scratch/tests"
