#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
temporary=$(mktemp -d)
trap 'rm -rf "$temporary"' EXIT
mkdir "$temporary/bin" "$temporary/input"
printf 'test checkpoint\n' >"$temporary/source"
export TEST_CHECKPOINT_SOURCE="$temporary/source"
export TEST_DOWNLOAD_LOG="$temporary/downloads"
cat >"$temporary/bin/curl" <<'EOF'
#!/bin/sh
set -eu
echo download >>"$TEST_DOWNLOAD_LOG"
if [ "${TEST_DOWNLOAD_FAIL:-0}" = 1 ]; then
    echo 'Simulated download failure' >&2
    exit 22
fi
while [ "$#" -gt 0 ]; do
    if [ "$1" = --output ]; then
        cp "$TEST_CHECKPOINT_SOURCE" "$2"
        exit 0
    fi
    shift
done
exit 1
EOF
chmod +x "$temporary/bin/curl"
export PATH="$temporary/bin:$PATH"
export MATCHANYTHING_CHECKPOINT_URL=https://example.invalid/model.ckpt
MATCHANYTHING_CHECKPOINT_SHA256=$(sha256sum "$temporary/source" | cut -d ' ' -f 1)
export MATCHANYTHING_CHECKPOINT_SHA256
target="$temporary/input/model with spaces.ckpt"

sh "$root/download-checkpoint.sh" "$target"
cmp "$target" "$temporary/source"
test "$(stat -c %a "$target")" = 644
sh "$root/download-checkpoint.sh" "$target"
test "$(wc -l <"$TEST_DOWNLOAD_LOG")" -eq 1

printf 'previous checkpoint\n' >"$target"
cp "$target" "$temporary/previous"
if TEST_DOWNLOAD_FAIL=1 sh "$root/download-checkpoint.sh" "$target"; then
    echo 'Download failure unexpectedly accepted' >&2
    exit 1
fi
cmp "$target" "$temporary/previous"
if MATCHANYTHING_CHECKPOINT_SHA256=0000000000000000000000000000000000000000000000000000000000000000 \
    sh "$root/download-checkpoint.sh" "$target"; then
    echo 'Checksum mismatch unexpectedly accepted' >&2
    exit 1
fi
cmp "$target" "$temporary/previous"
if MATCHANYTHING_CHECKPOINT_SHA256=invalid sh "$root/download-checkpoint.sh" "$target"; then
    echo 'Invalid checksum unexpectedly accepted' >&2
    exit 1
fi
test -z "$(find "$temporary/input" -name '*.tmp.*' -print)"
sh "$root/download-checkpoint.sh" "$target"
cmp "$target" "$temporary/source"
echo 'PASS: verified cache, replacement, failed download, checksum rejection and cleanup'
