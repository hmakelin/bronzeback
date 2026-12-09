#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/gst-inspect-1.0" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$tmp/gst-launch-1.0" <<'EOF'
#!/bin/sh
printf '%s\n' "$@"
EOF
chmod +x "$tmp/gst-inspect-1.0" "$tmp/gst-launch-1.0"
cp /etc/hosts "$tmp/ortho image"

args=(PATH="$tmp:/usr/bin:/bin" BRONZEBACK_DEFAULTS_FILE="$tmp/missing"
    BRONZEBACK_VIDEO_DEVICE=/dev/null BRONZEBACK_MODEL_PATH=/etc/hosts
    BRONZEBACK_ORTHO_DATASET="$tmp/ortho image")
output=$(env -i "${args[@]}" BRONZEBACK_DEM_DATASET=/unused \
    BRONZEBACK_DEM_VERTICAL_DATUM=AGL bash "$root/bin/bronzeback-core")
grep -Fxq "dataset=$tmp/ortho image" <<<"$output"
grep -Fxq 'dataset=/usr/share/bronzeback/flat-zero.vrt' <<<"$output"
grep -Fxq 'application/x-wkb,crs=EPSG:4326' <<<"$output"
grep -Fxq 'geocamerafootprint' <<<"$output"
grep -Fxq 'hfov=1.57079632679' <<<"$output"
grep -Fxq 'vfov=1.28700221759' <<<"$output"
grep -Fxq 'mav2geo' <<<"$output"
grep -Fxq 'allow-msgids=33' <<<"$output"
grep -Fxq 'geo2mav' <<<"$output"
grep -Fxq 'message=43003' <<<"$output"
[[ $(grep -Fxc 'georasterquery' <<<"$output") -eq 2 ]]
grep -Fxq 'matcher.ortho' <<<"$output"
grep -Fxq 'matcher.dem' <<<"$output"
grep -Fxq 'matcher.visualization' <<<"$output"
if grep -Eq 'georastersample|terrain-reference|/unused|bronzebacknadir|bronzebackmapsrc|bronzebackonnxmatcher|wmts' <<<"$output"; then
    echo 'Terrain dataset or legacy element unexpectedly present' >&2
    exit 1
fi
cat >"$tmp/defaults" <<'EOF'
BRONZEBACK_MODEL_PATH=/bad/model
BRONZEBACK_FOCAL_LENGTH_X=400
EOF
output=$(env -i "${args[@]}" BRONZEBACK_DEFAULTS_FILE="$tmp/defaults" \
    bash "$root/bin/bronzeback-core")
grep -Fxq 'model-path=/etc/hosts' <<<"$output"
grep -Fxq 'focal-length-x=400' <<<"$output"
printf 'PASS: imagery-only pipeline and flat matcher input\n'