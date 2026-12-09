#!/bin/bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
root=$(mktemp -d)
project=bronzeback-map-test-$$
compose=(docker compose -p "$project" -f "$repo/compose/docker-compose.yaml" -f "$root/compose.yaml")
failed_compose=(docker compose -p "$project-failed" -f "$repo/compose/docker-compose.yaml" -f "$root/compose.yaml")
startup_compose=(docker compose -p "$project-startup" -f "$repo/compose/docker-compose.yaml" -f "$root/startup.yaml")
image=${BRONZEBACK_IMAGE:-bronzeback-gis:debian13}
cleanup() {
    status=$?
    if (( status != 0 )); then
        "${compose[@]}" logs >&2 || true
    fi
    "${compose[@]}" down --volumes --remove-orphans >/dev/null 2>&1 || true
    "${failed_compose[@]}" down --volumes --remove-orphans >/dev/null 2>&1 || true
    "${startup_compose[@]}" down --volumes --remove-orphans >/dev/null 2>&1 || true
    rm -rf "$root"
}
trap cleanup EXIT

mkdir -p "$root/host/orthoimagery"
docker run --rm --entrypoint bash -v "$root/host:/data" "$image" -c '
gdal_create -q -of GTiff -outsize 1024 1024 -bands 3 -burn 42 -a_srs EPSG:3857 \
    -a_ullr 2671667 8625823 2675229 8622261 /data/orthoimagery/image.jp2
'
cat >"$root/gdown" <<'EOF'
#!/bin/bash
set -euo pipefail
[[ ${TEST_FAIL_DOWNLOAD:-0} != 1 ]] || exit 1
[[ $# == 6 && $1 == --folder && $2 == --retries && $3 == 3 && $4 == --output ]]
[[ $6 == https://drive.google.com/drive/folders/1l_FBE2f5VPE_PMERi8tATkP2K4n-CzBu ]]
cp -a /fixture/orthoimagery "$5"
EOF
chmod +x "$root/gdown"
cat >"$root/compose.yaml" <<EOF
services:
  download-maps:
    environment:
      TEST_FAIL_DOWNLOAD: "\${TEST_FAIL_DOWNLOAD:-0}"
    volumes:
      - "$root/host:/fixture:ro"
      - "$root/gdown:/opt/gdown/bin/gdown:ro"
EOF

"${compose[@]}" build download-maps
"${compose[@]}" up -d --wait --wait-timeout 180 gis
[[ $("${compose[@]}" ps -a --format json download-maps | grep -c '"ExitCode":0') -eq 1 ]]
"${compose[@]}" exec -T gis gdalinfo /var/lib/bronzeback/index/orthoimagery.gti.gpkg | grep -q '^Driver: GTI/'
"${compose[@]}" exec -T gis test ! -e /var/lib/bronzeback/index/elevation.gti.gpkg
docker run --rm --entrypoint test -v "${project}_bronzeback-data:/var/lib/bronzeback:ro" \
  "$image" -r /var/lib/bronzeback/index/orthoimagery.gti.gpkg
cog=/var/lib/bronzeback/managed/orthoimagery/image.jp2.tif
inode=$("${compose[@]}" exec -T gis stat -c %i "$cog")
TEST_FAIL_DOWNLOAD=1 "${compose[@]}" up -d --wait --wait-timeout 180 --force-recreate gis
"${compose[@]}" logs download-maps | grep -q 'Using cached maps'
[[ $("${compose[@]}" exec -T gis stat -c %i "$cog") == "$inode" ]]
if TEST_FAIL_DOWNLOAD=1 \
    "${failed_compose[@]}" up -d --wait --wait-timeout 60 gis; then
  printf 'Compose unexpectedly accepted a failed map download\n' >&2
  exit 1
fi
failed_gis=$("${failed_compose[@]}" ps -aq gis)
[[ -z $failed_gis || $(docker inspect --format '{{.State.Running}}' "$failed_gis") == false ]]

cat >"$root/startup.yaml" <<'EOF'
services:
  gis:
    image: debian:trixie-slim
    entrypoint: ["/bin/sh", "-c"]
    command: ["exec tail -f /dev/null"]
    depends_on: !reset {}
    healthcheck:
      test: ["CMD", "test", "-f", "/tmp/ready"]
      interval: 1s
      timeout: 1s
      start_period: 0s
      retries: 1
  matchanything-ckpt-download:
    image: debian:trixie-slim
    entrypoint: ["/bin/true"]
    command: []
  matchanything-model-prepare:
    image: debian:trixie-slim
    entrypoint: ["/bin/true"]
    command: []
  core:
    image: debian:trixie-slim
    entrypoint: ["/bin/sh", "-c"]
    command: ["exec tail -f /dev/null"]
    devices: !reset []
    network_mode: none
  matches-viewer:
    image: debian:trixie-slim
    entrypoint: ["/bin/sh", "-c"]
    command: ["exec tail -f /dev/null"]
    network_mode: none
    volumes: !reset []
  ardupilot:
    image: debian:trixie-slim
    entrypoint: ["/bin/sh", "-c"]
    command: ["exec tail -f /dev/null"]
    devices: !reset []
    ports: !reset []
    group_add: !reset []
    network_mode: none
EOF
if "${startup_compose[@]}" up -d --no-build core matches-viewer ardupilot; then
  printf 'Services unexpectedly started while GIS was unhealthy\n' >&2
  exit 1
fi
for service in core matches-viewer ardupilot; do
  container=$("${startup_compose[@]}" ps -aq "$service")
  [[ -z $container || $(docker inspect --format '{{.State.StartedAt}}' "$container") == 0001-01-01T00:00:00Z ]]
done
"${startup_compose[@]}" exec -T gis touch /tmp/ready
"${startup_compose[@]}" up -d --no-build --wait --wait-timeout 30 core matches-viewer ardupilot
printf 'PASS: GIS conversion, cached restart, and dependent startup gating\n'