#!/bin/bash
# Integration test; requires GDAL >= 3.9 with COG, GPKG, and GTI drivers.
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
indexer=$script_dir/../bin/bronzeback-indexer
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT

export BRONZEBACK_INCOMING_DIR=$root/webdav
export BRONZEBACK_MANAGED_DIR=$root/managed
export BRONZEBACK_INDEX_DIR=$root/index
export BRONZEBACK_READY_FILE=$root/index/.ready
export BRONZEBACK_INDEX_DEBOUNCE=1
export BRONZEBACK_INDEX_MAX_DELAY=2
export BRONZEBACK_COLOR_BITS=8
mkdir -p \
    "$root/webdav/orthoimagery/area with spaces" \
    "$root/managed/orthoimagery" \
    "$root/index" \
    "$root/bin"

ortho_index=$root/index/orthoimagery.gti.gpkg
ortho_source="$root/webdav/orthoimagery/area with spaces/Image.TIF"

run_once() {
    bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"
}

assert_count() {
    if [[ ! -s $1 ]]; then
        cat "$root/stderr" >&2
        printf 'expected catalog is missing: %s\n' "$1" >&2
        return 1
    fi
    ogrinfo -al -so "$1" >"$root/ogrinfo"
    grep -qx "Feature Count: $2" "$root/ogrinfo"
}

assert_cog() {
    local info
    if [[ ! -s $1 ]]; then
        cat "$root/stderr" >&2
        printf 'expected COG is missing: %s\n' "$1" >&2
        return 1
    fi
    info=$(gdalinfo "$1")
    grep -q '^Driver: GTiff/GeoTIFF' <<<"$info"
    grep -q 'LAYOUT=COG' <<<"$info"
    grep -q 'COMPRESSION=' <<<"$info"
    grep -q 'Block=' <<<"$info"
    grep -q 'Overviews:' <<<"$info"
    grep -q '^Band 1 .*ColorInterp=Gray' <<<"$info"
    if grep -q '^Band 2 ' <<<"$info"; then
        return 1
    fi
    gdalsrsinfo -o epsg "$1" | grep -q 'EPSG:3857'
}

gdal_create -q -of GTiff -outsize 1024 1024 -bands 3 \
    -burn 42 -a_srs EPSG:3857 \
    -a_ullr 2671667 8625823 2675229 8622261 "$ortho_source"
printf 'not a raster\n' >"$root/webdav/orthoimagery/unsupported.txt"
cp "$ortho_source" "$root/webdav/.hidden.TIF"
run_once

ortho_cog="$root/managed/orthoimagery/area with spaces/Image.TIF.tif"
grep -Fq "processing $ortho_source" "$root/stdout"
assert_cog "$ortho_cog"
gdalinfo "$ortho_cog" | grep -q 'JPEG_QUALITY=70'
/usr/bin/python3 - "$ortho_source" "$ortho_cog" <<'PY'
import sys
from osgeo import gdal

gdal.UseExceptions()
source, cog = (gdal.Open(path) for path in sys.argv[1:])
assert (source.RasterXSize, source.RasterYSize) == (cog.RasterXSize, cog.RasterYSize)
assert source.GetGeoTransform() == cog.GetGeoTransform()
assert source.GetSpatialRef().IsSame(cog.GetSpatialRef())
band = cog.GetRasterBand(1)
for x, y in ((0, 0), (1023, 0), (0, 1023), (1023, 1023)):
    assert band.ReadAsArray(x, y, 1, 1)[0, 0] == 42
    assert band.GetMaskBand().ReadAsArray(x, y, 1, 1)[0, 0] == 255
PY
[[ $(stat -c '%a' "$ortho_cog") == 640 ]]
grep -q 'ignoring unsupported or non-raster input' "$root/stderr"
[[ ! -e $root/managed/orthoimagery/.hidden.TIF.tif ]]

assert_count "$ortho_index" 1
[[ -f $BRONZEBACK_READY_FILE ]]
inode=$(stat -c %i "$ortho_cog")
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_GDALTRANSLATE=/bin/false \
    bash "$indexer" >"$root/startup-stdout" 2>"$root/startup-stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
[[ $(stat -c %i "$ortho_cog") == "$inode" ]]
[[ -f $BRONZEBACK_READY_FILE ]]
old_config=$(printf '%s\0' grayscale-v1 JPEG 70 512 cubic | sha256sum)
printf '%s\n' "${old_config%% *}" >"$root/index/.cog-config-sha256"
if BRONZEBACK_INOTIFYWAIT=/bin/true \
    bash "$indexer" >"$root/startup-stdout" 2>"$root/startup-stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
grep -q 'COG settings changed' "$root/startup-stdout"
[[ $(stat -c %i "$ortho_cog") != "$inode" ]]
inode=$(stat -c %i "$ortho_cog")
rm "$BRONZEBACK_READY_FILE"
rm "$root/index/.cog-config-sha256"
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_GDALTRANSLATE=/bin/false \
    bash "$indexer" >"$root/startup-stdout" 2>"$root/startup-stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
[[ $(stat -c %i "$ortho_cog") == "$inode" ]]
[[ ! -e $BRONZEBACK_READY_FILE ]]
[[ ! -e $root/index/.cog-config-sha256 ]]
grep -q 'watching' "$root/startup-stdout"
grep -q 'inotifywait stopped unexpectedly' "$root/startup-stderr"
if BRONZEBACK_INOTIFYWAIT=/bin/true \
    bash "$indexer" >"$root/startup-stdout" 2>"$root/startup-stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
[[ -f $BRONZEBACK_READY_FILE ]]
[[ -s $root/index/.cog-config-sha256 ]]
[[ $(stat -c %i "$ortho_cog") != "$inode" ]]
inode=$(stat -c %i "$ortho_cog")
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_COMPRESSION=LZW \
    bash "$indexer" >"$root/startup-stdout" 2>"$root/startup-stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
[[ $(stat -c %i "$ortho_cog") != "$inode" ]]
[[ -f $BRONZEBACK_READY_FILE ]]
grep -q 'COG settings changed' "$root/startup-stdout"
gdalinfo "$ortho_cog" | grep -q 'COMPRESSION=LZW'
printf 'invalid cached COG\n' >"$ortho_cog"
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_COMPRESSION=LZW \
    bash "$indexer" >"$root/startup-stdout" 2>"$root/startup-stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
[[ -f $BRONZEBACK_READY_FILE ]]
assert_cog "$ortho_cog"
gdalinfo "$ortho_index" | grep -q '^Driver: GTI/'
ogrinfo -al "$ortho_index" | grep -Fq "location (String) = $ortho_cog"
ogrinfo -al -so "$ortho_index" | grep -q 'src_srs: String'

gdal_translate -q -projwin 24.002 60.998 24.01 60.99 \
    -projwin_srs EPSG:4326 -of GTiff "$ortho_index" "$root/ortho-window.tif"
gdalinfo -stats "$root/ortho-window.tif" | grep -q 'STATISTICS_MEAN=42'

gdal_create -q -of GTiff -outsize 512 512 -bands 1 -burn 84 \
    -a_srs EPSG:4326 -a_ullr 24.04 61 24.05 60.99 \
    "$root/webdav/orthoimagery/geographic.tif"
BRONZEBACK_COMPRESSION=LZW run_once
assert_count "$ortho_index" 2
gdal_translate -q -projwin 24.042 60.998 24.048 60.992 \
    -projwin_srs EPSG:4326 -of GTiff "$ortho_index" "$root/geographic-window.tif"
gdalinfo -stats "$root/geographic-window.tif" | grep -q 'STATISTICS_MEAN=84'
rm "$root/webdav/orthoimagery/geographic.tif"
BRONZEBACK_COMPRESSION=LZW run_once
assert_count "$ortho_index" 1

gdal_create -q -of GTiff -outsize 1024 1024 -bands 3 \
    -burn 43 -a_srs EPSG:3857 \
    -a_ullr 2671667 8625823 2675229 8622261 "$ortho_source"
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_COMPRESSION=LZW \
    bash "$indexer" >"$root/startup-stdout" 2>"$root/startup-stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
[[ -f $BRONZEBACK_READY_FILE ]]
gdalinfo -stats "$ortho_cog" | grep -q 'STATISTICS_MEAN=43'

cp "$ortho_cog" "$root/valid-cog"
printf 'replacement is invalid\n' >"$ortho_source"
run_once
cmp "$ortho_cog" "$root/valid-cog"
assert_count "$ortho_index" 1
[[ ! -e $BRONZEBACK_READY_FILE ]]
gdalinfo "$ortho_index" | grep -q '^Driver: GTI/'
cp "$root/valid-cog" "$ortho_source"

gdal_create -q -of GTiff -outsize 16 16 -bands 1 -burn 7 \
    -a_srs EPSG:4326 -a_ullr 25 61 25.01 60.99 \
    "$root/webdav/orthoimagery/index-failure.bin"
cat >"$root/bin/fail-gdaltindex" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$root/bin/fail-gdaltindex"
cat >"$root/bin/fail-gdaltranslate" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$root/bin/fail-gdaltranslate"
BRONZEBACK_GDALTRANSLATE=$root/bin/fail-gdaltranslate run_once
[[ ! -e $BRONZEBACK_READY_FILE ]]
grep -q 'FAILED to convert or validate' "$root/stderr"
cp "$ortho_index" "$root/valid-ortho-index"
BRONZEBACK_GDALTINDEX=$root/bin/fail-gdaltindex run_once
cmp "$ortho_index" "$root/valid-ortho-index"
grep -q 'keeping the previous catalog' "$root/stderr"
[[ ! -e $BRONZEBACK_READY_FILE ]]

rm "$root/webdav/orthoimagery/index-failure.bin"
cp "$root/valid-cog" "$ortho_source"
mv "$ortho_source" "$root/webdav/orthoimagery/renamed image.tif"
run_once
[[ ! -e $ortho_cog ]]
[[ -f $BRONZEBACK_READY_FILE ]]
renamed_ortho="$root/managed/orthoimagery/renamed image.tif.tif"
[[ -s $renamed_ortho ]]
assert_count "$ortho_index" 1
ogrinfo -al "$ortho_index" | grep -Fq "location (String) = $renamed_ortho"

rm "$root/webdav/orthoimagery/renamed image.tif" "$root/webdav/orthoimagery/unsupported.txt"
run_once
[[ ! -e $renamed_ortho ]]
[[ ! -e $ortho_cog ]]
[[ ! -e $ortho_index ]]
[[ ! -e $root/index/elevation.gti.gpkg ]]
[[ ! -e $BRONZEBACK_READY_FILE ]]

grep -q '^Depends: adduser,$' "$script_dir/../debian/control"
if grep -Eiq 'apache|webdav|mapserver|mapcache|wms|wmts' "$script_dir/../debian/control"; then
    printf 'map service dependency unexpectedly present\n' >&2
    exit 1
fi
grep -q '^PrivateNetwork=yes$' \
    "$script_dir/../debian/bronzeback-gis.bronzeback-indexer.service"
grep -q '^RestrictAddressFamilies=AF_UNIX$' \
    "$script_dir/../debian/bronzeback-gis.bronzeback-indexer.service"

printf 'PASS: managed COGs, local GTI queries, reconciliation, failures, and paths\n'
