#!/bin/bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
indexer=$script_dir/../bin/bronzeback-indexer
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT

export BRONZEBACK_INCOMING_DIR=$root/incoming
export BRONZEBACK_MANAGED_DIR=$root/managed
export BRONZEBACK_INDEX_DIR=$root/index
export BRONZEBACK_READY_FILE=$root/index/.ready
export BRONZEBACK_COLOR_BITS=8
mkdir -p "$BRONZEBACK_INCOMING_DIR/orthoimagery" \
    "$BRONZEBACK_MANAGED_DIR/orthoimagery" "$BRONZEBACK_INDEX_DIR"

source=$BRONZEBACK_INCOMING_DIR/orthoimagery/image.tif
cog=$BRONZEBACK_MANAGED_DIR/orthoimagery/image.tif.tif
/usr/bin/python3 - "$source" <<'PY'
import sys
import numpy as np
from osgeo import gdal, osr

gdal.UseExceptions()
ds = gdal.GetDriverByName("GTiff").Create(sys.argv[1], 4097, 2049, 1, gdal.GDT_Byte)
srs = osr.SpatialReference()
srs.ImportFromEPSG(3857)
ds.SetProjection(srs.ExportToWkt())
ds.SetGeoTransform((0, 1, 0, 2049, 0, -1))
band = ds.GetRasterBand(1)
band.Fill(80)
band.CreateMaskBand(gdal.GMF_PER_DATASET)
mask = np.full((2049, 4097), 255, dtype=np.uint8)
mask[:, :1024] = 0
band.GetMaskBand().WriteArray(mask)
ds = None
PY

bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"
/usr/bin/python3 - "$cog" <<'PY'
import sys
from osgeo import gdal

gdal.UseExceptions()
ds = gdal.Open(sys.argv[1])
band = ds.GetRasterBand(1)
sizes = [(band.GetOverview(i).XSize, band.GetOverview(i).YSize)
         for i in range(band.GetOverviewCount())]
assert sizes == [(1025, 513), (257, 129)]
assert 0.06 < sum(x * y for x, y in sizes) / (4097 * 2049) < 0.07
mask = band.GetMaskBand()
assert mask.GetOverviewCount() == 2
assert mask.GetOverview(0).ReadAsArray(10, 10, 1, 1)[0, 0] == 0
assert mask.GetOverview(0).ReadAsArray(500, 10, 1, 1)[0, 0] == 255
PY

inode=$(stat -c %i "$cog")
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_OVERVIEW_FACTOR=2 \
        bash "$indexer" >"$root/stdout" 2>"$root/stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
grep -q 'COG settings changed' "$root/stdout"
[[ $(stat -c %i "$cog") != "$inode" ]]
[[ -f $BRONZEBACK_READY_FILE ]]
/usr/bin/python3 - "$cog" <<'PY'
import sys
from osgeo import gdal

gdal.UseExceptions()
ds = gdal.Open(sys.argv[1])
band = ds.GetRasterBand(1)
sizes = [(band.GetOverview(i).XSize, band.GetOverview(i).YSize)
         for i in range(band.GetOverviewCount())]
assert sizes == [(2049, 1025), (1025, 513), (513, 257), (257, 129)]
assert 0.32 < sum(x * y for x, y in sizes) / (4097 * 2049) < 0.34
assert band.GetMaskBand().GetOverviewCount() == 4
PY

inode=$(stat -c %i "$cog")
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_OVERVIEW_FACTOR=3 \
        bash "$indexer" >"$root/stdout" 2>"$root/stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
grep -q 'COG settings changed' "$root/stdout"
[[ $(stat -c %i "$cog") != "$inode" ]]
/usr/bin/python3 - "$cog" <<'PY'
import sys
from osgeo import gdal

gdal.UseExceptions()
ds = gdal.Open(sys.argv[1])
band = ds.GetRasterBand(1)
assert [(band.GetOverview(i).XSize, band.GetOverview(i).YSize)
        for i in range(band.GetOverviewCount())] == [(1366, 683), (456, 228)]
assert band.GetMaskBand().GetOverviewCount() == 2
PY

inode=$(stat -c %i "$cog")
config=$(<"$root/index/.cog-config-sha256")
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_OVERVIEW_FACTOR=5 BRONZEBACK_GDALADDO=/bin/false \
        bash "$indexer" >"$root/stdout" 2>"$root/stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
grep -q 'FAILED to create overviews' "$root/stderr"
[[ $(stat -c %i "$cog") == "$inode" ]]
[[ $(<"$root/index/.cog-config-sha256") == "$config" ]]
[[ ! -e $BRONZEBACK_READY_FILE ]]

for factor in 0 1 1025 abc; do
    if BRONZEBACK_OVERVIEW_FACTOR=$factor bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"; then
        printf 'Invalid overview factor %s unexpectedly succeeded\n' "$factor" >&2
        exit 1
    fi
    grep -q 'overview factor must be an integer from 2 to 1024' "$root/stderr"
done

printf 'PASS: configurable COG overviews and masks\n'
