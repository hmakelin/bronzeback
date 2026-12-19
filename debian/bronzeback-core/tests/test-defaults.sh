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

output=$(env -i PATH="$tmp:/usr/bin:/bin" BRONZEBACK_DEFAULTS_FILE="$tmp/missing" \
    BRONZEBACK_VIDEO_DEVICE=/dev/null BRONZEBACK_MODEL_PATH=/etc/hosts \
    BRONZEBACK_ORTHO_DATASET=/etc/hosts \
    bash "$root/bin/bronzeback-core")

for property in focal-length-x=320 focal-length-y=320 \
                principal-point-x=319.5 principal-point-y=239.5; do
    [[ $(grep -Fxc "$property" <<<"$output") -eq 2 ]]
done
grep -Fxq 'camera-mount-yaw-deg=90' <<<"$output"
[[ $(grep -Fc 'framerate=5/1' <<<"$output") -eq 4 ]]

(
    # shellcheck source=/dev/null
    source "$root/default/bronzeback-core"
    [[ $BRONZEBACK_FOCAL_LENGTH_X == 320 ]]
    [[ $BRONZEBACK_FOCAL_LENGTH_Y == 320 ]]
    [[ $BRONZEBACK_PRINCIPAL_POINT_X == 319.5 ]]
    [[ $BRONZEBACK_PRINCIPAL_POINT_Y == 239.5 ]]
    [[ $BRONZEBACK_CAMERA_MOUNT_YAW_DEG == 90 ]]
)

output=$(env -i PATH="$tmp:/usr/bin:/bin" BRONZEBACK_DEFAULTS_FILE="$tmp/missing" \
    BRONZEBACK_VIDEO_DEVICE=/dev/null BRONZEBACK_MODEL_PATH=/etc/hosts \
    BRONZEBACK_ORTHO_DATASET=/etc/hosts \
    BRONZEBACK_FOCAL_LENGTH_X=500 BRONZEBACK_CAMERA_MOUNT_YAW_DEG=180 BRONZEBACK_FRAMERATE=1/1 \
    bash "$root/bin/bronzeback-core")
[[ $(grep -Fxc 'focal-length-x=500' <<<"$output") -eq 2 ]]
grep -Fxq 'camera-mount-yaw-deg=180' <<<"$output"
[[ $(grep -Fc 'framerate=1/1' <<<"$output") -eq 4 ]]
