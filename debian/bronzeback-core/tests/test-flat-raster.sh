#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

gst-launch-1.0 -q geoquerysrc 'geometry=POINT Z (24.5 60.25 100)' \
    '!' 'application/x-wkb,crs=EPSG:4326,framerate=0/1' \
    '!' geocamerafootprint hfov=1.57079632679 vfov=1.28700221759 \
    '!' georasterquery "dataset=$root/data/flat-zero.vrt" \
    '!' 'application/x-georaster,datatype=f32,bands=1,layout=pixel-interleaved,width=8,height=8,framerate=0/1' \
    '!' filesink "location=$tmp/flat.raw"
[[ $(wc -c <"$tmp/flat.raw") -eq 256 ]]
[[ -z $(od -An -v -tu1 "$tmp/flat.raw" | tr -d ' 0\n') ]]
if [[ -n ${BRONZEBACK_TEST_MODEL:-} ]]; then
    gst-launch-1.0 -q -e \
        georeference name=matcher "model-path=$BRONZEBACK_TEST_MODEL" \
            focal-length-x=128 focal-length-y=128 sync-tolerance-ms=1000 \
            visualize-matches=true '!' fakesink \
        matcher.visualization '!' queue '!' filesink "location=$tmp/visualization.raw" \
        videotestsrc is-live=true num-buffers=1 pattern=black \
            '!' 'video/x-raw,format=GRAY8,width=256,height=192,framerate=1/1' '!' matcher.query \
        geoquerysrc is-live=true do-timestamp=true num-buffers=1 framerate=1/1 \
            'geometry=POINT Z (24.5 60.25 100)' \
            '!' 'application/x-wkb,crs=EPSG:4326,framerate=1/1' \
            '!' geocamerafootprint hfov=1.57079632679 vfov=1.28700221759 '!' tee name=footprint \
        footprint. '!' queue '!' georasterquery "dataset=$root/data/flat-zero.vrt" \
            '!' 'video/x-raw,format=GRAY8,width=256,height=192,framerate=1/1' '!' queue '!' matcher.ortho \
        footprint. '!' queue '!' georasterquery "dataset=$root/data/flat-zero.vrt" \
            '!' 'application/x-georaster,datatype=f32,bands=1,layout=pixel-interleaved,width=256,height=192,framerate=1/1' \
            '!' queue '!' matcher.dem
    [[ $(wc -c <"$tmp/visualization.raw") -eq 294912 ]]
fi
printf 'PASS: flat zero-height raster query\n'