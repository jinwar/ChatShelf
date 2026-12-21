#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=ChatShelf.app
pin="$HOME/Library/Application Support/ChatShelf/signing.sha1"
if [[ -f "$pin" ]]; then
    identity=$(cat "$pin")
    [[ "$identity" =~ ^[0-9A-F]{40}$ ]] || { echo "Invalid signing fingerprint." >&2; exit 1; }
    requirement="identifier \"local.gjin.ChatShelf\" and certificate leaf = H\"$identity\""
    /usr/bin/codesign --force --sign "$identity" --timestamp=none \
        --requirements "=designated => $requirement" "$app"
    /usr/bin/codesign --verify --strict -R="$requirement" "$app"
else
    echo "No personal signing identity configured. Building ad hoc."
    /usr/bin/codesign --force --sign - "$app"
fi
/usr/bin/codesign --verify --strict "$app"
