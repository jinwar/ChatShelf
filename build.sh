#!/bin/bash
set -eu
cd "$(dirname "$0")"
source ./zstd.sh
dest=ChatShelf.app/Contents
mkdir -p "$dest/MacOS"
mkdir -p "$dest/Resources"
cp ChatShelf.icns Zstandard-LICENSE.txt "$dest/Resources/"
cat > "$dest/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ChatShelf</string>
<key>CFBundleIdentifier</key><string>local.gjin.ChatShelf</string>
<key>CFBundleName</key><string>ChatShelf</string>
<key>CFBundleVersion</key><string>16</string>
<key>CFBundleIconFile</key><string>ChatShelf.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc -target arm64-apple-macosx14.0 -module-cache-path "${TMPDIR:-/tmp}/ChatShelfModules" -parse-as-library -import-objc-header "$ZSTD_PREFIX/include/zstd.h" ChatShelf.swift Observer.swift Sync.swift NativeTitles.swift "$ZSTD_PREFIX/lib/libzstd.a" -o "$dest/MacOS/ChatShelf"
codesign --force --sign - ChatShelf.app
codesign --verify ChatShelf.app
if [[ "${1:-}" != "--build-only" ]]; then bash install.sh; fi
