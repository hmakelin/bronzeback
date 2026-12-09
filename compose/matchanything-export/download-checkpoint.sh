#!/bin/sh
set -eu

target=${1:?Checkpoint destination is required}
: "${MATCHANYTHING_CHECKPOINT_URL:?Checkpoint URL is required}"
: "${MATCHANYTHING_CHECKPOINT_SHA256:?Checkpoint SHA-256 is required}"
if ! printf '%s\n' "$MATCHANYTHING_CHECKPOINT_SHA256" | grep -Eq '^[0-9a-f]{64}$'; then
    echo 'Checkpoint SHA-256 must contain 64 lowercase hexadecimal characters' >&2
    exit 1
fi

mkdir -p "$(dirname "$target")"
exec 9>"$target.lock"
flock 9

verify() {
    printf '%s  %s\n' "$MATCHANYTHING_CHECKPOINT_SHA256" "$1" | sha256sum --check --status
}

if [ -f "$target" ]; then
    if verify "$target"; then
        echo "Using verified checkpoint: $target"
        exit 0
    fi
    echo "Cached checkpoint checksum mismatch; downloading replacement: $target" >&2
fi

temporary=$(mktemp "$target.tmp.XXXXXX")
trap 'rm -f "$temporary"' EXIT
trap 'exit 1' HUP INT TERM
echo "Downloading checkpoint from $MATCHANYTHING_CHECKPOINT_URL"
curl --fail --location --show-error --retry 3 --connect-timeout 30 --max-time 600 \
    --proto '=https' --proto-redir '=https' \
    --output "$temporary" "$MATCHANYTHING_CHECKPOINT_URL"
if ! verify "$temporary"; then
    echo 'Downloaded checkpoint checksum mismatch; existing checkpoint retained' >&2
    exit 1
fi
chmod 0644 "$temporary"
mv -f "$temporary" "$target"
echo "Checkpoint verified and installed: $target"
