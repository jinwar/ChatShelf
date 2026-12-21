#!/bin/bash
set -eu
cd "$(dirname "$0")"
bundle="ChatShelf Observer.app"
if [[ -e "$bundle" && "${1:-}" != "--update-observer" ]]; then
    codesign --verify --strict "$bundle"
    echo 'Keeping the existing Accessibility identity.'
    exec bash install.sh --observer-only
fi
dest="$bundle/Contents"
mkdir -p "$dest/MacOS" "$dest/Resources"
cp ChatShelf.icns "$dest/Resources/"
cat > "$dest/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Observer</string>
<key>CFBundleIdentifier</key><string>local.gjin.ChatShelfObserver</string>
<key>CFBundleName</key><string>ChatShelf Observer</string>
<key>CFBundleDisplayName</key><string>ChatShelf Observer</string>
<key>LSUIElement</key><true/>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleIconFile</key><string>ChatShelf.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc -target arm64-apple-macosx14.0 -module-cache-path "${TMPDIR:-/tmp}/ChatShelfModules" Observer.swift -o "$dest/MacOS/Observer"
codesign --sign - --force --options runtime "$bundle"
codesign --verify --strict "$bundle"
bash install.sh "${1:---observer-only}"
