#!/bin/bash
# Set BRONZEBACK_CORE_IMAGE to also test geostream queries against both datasets.
# Exercise the installed bronzeback-gis package against disposable container data.
set -euo pipefail

container=bronzeback-test-$$-$RANDOM
volume=$container-data
cleanup() {
    if (( $? != 0 )); then
        docker logs "$container" >&2 || true
    fi
    docker rm -f "$container" >/dev/null 2>&1 || true
    docker volume rm "$volume" >/dev/null
}
trap cleanup EXIT
docker volume create "$volume" >/dev/null
image=${BRONZEBACK_IMAGE:-bronzeback-gis:debian13}
docker run --rm --entrypoint bash -v "$volume:/var/lib/bronzeback" "$image" -c '
mkdir -p /var/lib/bronzeback/incoming/orthoimagery
gdal_create -q -of GTiff -outsize 1024 1024 -bands 3 \
    -burn 42 -a_srs EPSG:3857 \
    -a_ullr 2671667 8625823 2675229 8622261 /var/lib/bronzeback/incoming/orthoimagery/image.TIF
'
docker run --detach --init --name "$container" \
    -v "$volume:/var/lib/bronzeback" \
    -e BRONZEBACK_INDEX_DEBOUNCE=1 \
    "$image" >/dev/null

wait_for() {
    local attempt
    for ((attempt=0; attempt<90; attempt++)); do
        if "$@" >/dev/null 2>&1; then return 0; fi
        sleep 1
    done
    docker logs "$container"
    printf 'Timed out waiting for: %s\n' "$*" >&2
    return 1
}

wait_for docker exec "$container" test -f /var/lib/bronzeback/index/.gis-ready
docker exec "$container" dpkg-query -W bronzeback-gis
for package in apache2 cgi-mapserver libapache2-mod-mapcache; do
    if docker exec "$container" dpkg-query -W "$package" >/dev/null 2>&1; then
        printf 'Unexpectedly installed package: %s\n' "$package" >&2
        exit 1
    fi
done

ortho_cog=/var/lib/bronzeback/managed/orthoimagery/image.TIF.tif
ortho_index=/var/lib/bronzeback/index/orthoimagery.gti.gpkg
wait_for docker exec "$container" test -s "$ortho_index"
docker exec "$container" gdalinfo "$ortho_cog" | grep -q 'LAYOUT=COG'
docker exec "$container" gdalsrsinfo -o epsg "$ortho_cog" | grep -q 'EPSG:3857'
docker exec "$container" gdalinfo "$ortho_index" | grep -q '^Driver: GTI/'
docker exec "$container" test ! -e /var/lib/bronzeback/index/elevation.gti.gpkg
docker exec "$container" test ! -d /var/lib/bronzeback/managed/elevation

docker exec "$container" gdal_translate -q \
    -projwin 24.002 60.998 24.01 60.99 -projwin_srs EPSG:4326 \
    "$ortho_index" /tmp/ortho-window.tif
docker exec "$container" gdalinfo -stats /tmp/ortho-window.tif |
    grep -q 'STATISTICS_MEAN=42'

if [[ -n ${BRONZEBACK_CORE_IMAGE:-} ]]; then
    docker run --rm --entrypoint bash -v "$volume:/var/lib/bronzeback:ro" \
        "$BRONZEBACK_CORE_IMAGE" -c '
set -euo pipefail
for dataset in /var/lib/bronzeback/index/orthoimagery.gti.gpkg \
    /var/lib/bronzeback/managed/orthoimagery/image.TIF.tif; do
    gst-launch-1.0 -q geoquerysrc "geometry=POLYGON ((24.003 60.997,24.009 60.997,24.009 60.991,24.003 60.991,24.003 60.997))" \
        "!" "application/x-wkb,crs=EPSG:4326,framerate=0/1" \
        "!" georasterquery "dataset=$dataset" \
        "!" "video/x-raw,format=GRAY8,width=32,height=32,framerate=0/1" \
        "!" filesink location=/tmp/query.raw
    [[ $(wc -c </tmp/query.raw) -eq 1024 ]]
    [[ -z $(od -An -v -tu1 /tmp/query.raw | tr -s " " "\n" | grep -v -E "^(42|)$") ]]
done
'
fi

docker exec "$container" bash -c '
for cmdline in /proc/[0-9]*/cmdline; do
    mapfile -d "" -t args < "$cmdline" 2>/dev/null || continue
    if [[ ${args[0]:-} == /bin/bash &&
            ${args[1]:-} == /usr/lib/bronzeback/bronzeback-indexer ]]; then
        pid=${cmdline#/proc/}
        kill "${pid%/cmdline}"
        exit
    fi
done
exit 1
'
stopped() { [[ $(docker inspect --format '{{.State.Running}}' "$container") == false ]]; }
wait_for stopped
[[ $(docker inspect --format '{{.State.ExitCode}}' "$container") != 0 ]]
printf 'PASS: Debian installation, managed COG/GTI queries, and supervision\n'
