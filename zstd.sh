# Locate a static Zstandard build so the installed app is self-contained.
for prefix in "${ZSTD_PREFIX:-}" /opt/homebrew/opt/zstd /usr/local/opt/zstd /opt/anaconda3; do
    if [[ -n "$prefix" && -f "$prefix/include/zstd.h" && -f "$prefix/lib/libzstd.a" ]]; then
        ZSTD_PREFIX="$prefix"
        break
    fi
done
if [[ ! -f "${ZSTD_PREFIX:-}/include/zstd.h" || ! -f "${ZSTD_PREFIX:-}/lib/libzstd.a" ]]; then
    echo 'Install zstd or set ZSTD_PREFIX to its installation directory.' >&2
    exit 1
fi
