#!/bin/bash
# Create a dedicated local identity once. No global trust settings are changed.
set -euo pipefail
umask 077
label="ChatShelf Local Signing"
keychain="$HOME/Library/Keychains/login.keychain-db"
config="$HOME/Library/Application Support/ChatShelf"
pin="$config/signing.sha1"
mkdir -p "$config"
if [[ -e "$pin" ]]; then
    echo "A signing identity is already configured. Keeping the existing key."
    exit 0
fi
if ! /usr/bin/security find-certificate -c "$label" "$keychain" >/dev/null 2>&1; then
    tmp=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/ChatShelf-sign.XXXXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    /usr/bin/openssl req -newkey rsa:3072 -nodes -x509 -sha256 -days 3650 \
        -subj "/CN=$label" -addext "basicConstraints=critical,CA:FALSE" \
        -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem"
    export TEMP_WRAP=$(/usr/bin/openssl rand -hex 32)
    /usr/bin/openssl pkcs12 -export -name "$label" -inkey "$tmp/key.pem" \
        -in "$tmp/cert.pem" -out "$tmp/identity.p12" -passout env:TEMP_WRAP
    /usr/bin/security import "$tmp/identity.p12" -k "$keychain" -f pkcs12 -P "$TEMP_WRAP" -x -T /usr/bin/codesign
    unset TEMP_WRAP
fi
fingerprint=$(/usr/bin/security find-identity -p codesigning "$keychain" | /usr/bin/awk -F'"' -v label="$label" '$2==label {split($1,f," "); print f[2]}' | sort -u)
[[ "$fingerprint" =~ ^[0-9A-F]{40}$ ]] || { echo "Expected one ChatShelf signing identity in the login Keychain." >&2; exit 1; }
printf '%s\n' "$fingerprint" > "$pin"
echo "Configured $label."
