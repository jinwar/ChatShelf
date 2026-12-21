#!/bin/bash
# Install signed builds in /Applications. Keep the approved helper unchanged
# unless an Observer update was explicitly requested.
set -eu
cd "$(dirname "$0")"
install_bundle() {
    local name="$1" identifier="$2" dest="/Applications/$1" staging
    [[ -d "$name" && ! -L "$name" && ! -L "$dest" ]] || { echo "Missing bundle or unexpected symlink: $name" >&2; return 1; }
    /usr/bin/codesign --verify --strict -R="identifier \"$identifier\"" "$name"
    if [[ -e "$dest" ]]; then
        /usr/bin/codesign --verify --strict -R="identifier \"$identifier\"" "$dest"
        if /usr/bin/diff -qr "$name" "$dest" >/dev/null; then
            echo "Already current: $dest"
            return
        fi
        if [[ "$name" == 'ChatShelf Observer.app' && "${mode}" != '--update-observer' ]]; then
            echo "Keeping approved helper: $dest"
            return
        fi
    fi
    staging=$(/usr/bin/mktemp -d /Applications/.ChatShelf-update.XXXXXXXX)
    /usr/bin/ditto "$name" "$staging/$name"
    /usr/bin/codesign --verify --strict "$staging/$name"
    /usr/bin/diff -qr "$name" "$staging/$name"
    if [[ -e "$dest" ]]; then
        /bin/mv "$dest" "$staging/previous"
    fi
    if ! /bin/mv "$staging/$name" "$dest"; then
        if [[ -d "$staging/previous" ]]; then /bin/mv "$staging/previous" "$dest"; fi
        return 1
    fi
    if [[ -d "$staging/previous" ]]; then
        /bin/mv "$staging/previous" "$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/ChatShelf-backup.XXXXXXXX")/previous"
    fi
    /bin/rmdir "$staging"
    echo "Installed $dest"
}
mode="${1:-}"
case "$mode" in ''|--observer-only|--update-observer) ;; *) exit 2 ;; esac
install_bundle "ChatShelf Observer.app" local.gjin.ChatShelfObserver
if [[ -z "$mode" ]]; then install_bundle ChatShelf.app local.gjin.ChatShelf; fi
