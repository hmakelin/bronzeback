#!/bin/bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
root=$(mktemp -d)
project=bronzeback-model-test-$$
compose=(docker compose -p "$project" -f "$repo/compose/docker-compose.yaml" -f "$root/compose.yaml")
failed_compose=(docker compose -p "$project-failed" -f "$repo/compose/docker-compose.yaml" -f "$root/compose.yaml")
cleanup() {
    status=$?
    if (( status != 0 )); then
        "${compose[@]}" logs >&2 || true
        "${failed_compose[@]}" logs >&2 || true
    fi
    "${compose[@]}" down --volumes --remove-orphans >/dev/null 2>&1 || true
    "${failed_compose[@]}" down --volumes --remove-orphans >/dev/null 2>&1 || true
    rm -rf "$root"
}
trap cleanup EXIT

cat >"$root/python" <<'EOF'
#!/bin/sh
set -eu
test "$1" = /app/export.py
test "$2" = --checkpoint && test "$3" = /input/model.ckpt
test "$4" = --output && test "$5" = /output/matchanything_eloftr.onnx
test "$6" = --height && test "$7" = "${MATCHANYTHING_MODEL_HEIGHT}"
test "$8" = --width && test "$9" = "${MATCHANYTHING_MODEL_WIDTH}"
test -s "$3"
printf '%s %s\n' "$7" "$9" >>/calls
test "${TEST_EXPORT_FAIL:-0}" != 1
printf 'model\n' >"$5"
EOF
chmod +x "$root/python"
touch "$root/calls"
chmod 666 "$root/calls"
cat >"$root/compose.yaml" <<EOF
services:
  core:
    image: debian:trixie-slim
    entrypoint: ["/bin/sh", "-ec"]
    command: ["test -s /opt/bronzeback/models/matchanything_eloftr.onnx"]
    devices: !reset []
    network_mode: none
    restart: "no"
  gis:
    image: debian:trixie-slim
    entrypoint: ["/bin/sh", "-ec"]
    command: ["touch /tmp/ready; exec tail -f /dev/null"]
    depends_on: !reset {}
    healthcheck:
      test: ["CMD", "test", "-f", "/tmp/ready"]
      interval: 1s
      timeout: 1s
      start_period: 0s
      retries: 5
  matchanything-ckpt-download:
    image: debian:trixie-slim
    entrypoint: ["/bin/sh", "-ec"]
    environment:
      TEST_CHECKPOINT: "\${TEST_CHECKPOINT:-checkpoint}"
    command: ["printf '%s' \"\$\$TEST_CHECKPOINT\" > /input/model.ckpt"]
  matchanything-model-prepare:
    image: debian:trixie-slim
    environment:
      TEST_EXPORT_FAIL: "\${TEST_EXPORT_FAIL:-0}"
    volumes:
      - "$root/python:/usr/local/bin/python:ro"
      - "$root/calls:/calls"
EOF

"${compose[@]}" up -d --no-build core
test "$(docker wait "$("${compose[@]}" ps -aq matchanything-model-prepare)")" = 0
test "$(docker wait "$("${compose[@]}" ps -aq core)")" = 0
test "$(wc -l <"$root/calls")" -eq 1
grep -Fxq '288 384' "$root/calls"
docker run --rm -v "${project}_matchanything-model:/output:ro" debian:trixie-slim \
    test -s /output/matchanything_eloftr.onnx
"${compose[@]}" up -d --no-build --force-recreate matchanything-model-prepare
test "$(docker wait "$("${compose[@]}" ps -aq matchanything-model-prepare)")" = 0
test "$(wc -l <"$root/calls")" -eq 1
TEST_CHECKPOINT=updated "${compose[@]}" up -d --no-build --force-recreate matchanything-model-prepare
test "$(docker wait "$("${compose[@]}" ps -aq matchanything-model-prepare)")" = 0
test "$(wc -l <"$root/calls")" -eq 2
MATCHANYTHING_MODEL_HEIGHT=480 MATCHANYTHING_MODEL_WIDTH=640 \
    "${compose[@]}" up -d --no-build --force-recreate matchanything-model-prepare
test "$(docker wait "$("${compose[@]}" ps -aq matchanything-model-prepare)")" = 0
test "$(wc -l <"$root/calls")" -eq 3
grep -Fxq '480 640' "$root/calls"
MATCHANYTHING_MODEL_HEIGHT=480 MATCHANYTHING_MODEL_WIDTH=640 \
    "${compose[@]}" up -d --no-build --force-recreate matchanything-model-prepare
test "$(docker wait "$("${compose[@]}" ps -aq matchanything-model-prepare)")" = 0
test "$(wc -l <"$root/calls")" -eq 3
if TEST_EXPORT_FAIL=1 "${failed_compose[@]}" up -d --no-build core; then
  printf 'Core unexpectedly started after a failed export\n' >&2
  exit 1
fi
if test "$(docker wait "$("${failed_compose[@]}" ps -aq matchanything-model-prepare)")" = 0; then
    printf 'Failed export unexpectedly succeeded\n' >&2
    exit 1
fi
docker run --rm -v "${project}-failed_matchanything-model:/output:ro" debian:trixie-slim \
    test ! -e /output/matchanything_eloftr.onnx
failed_core=$("${failed_compose[@]}" ps -aq core)
test -z "$failed_core" || test "$(docker inspect --format '{{.State.StartedAt}}' "$failed_core")" = '0001-01-01T00:00:00Z'
printf 'PASS: core startup, model cache, checkpoint and resolution changes, and failed export\n'