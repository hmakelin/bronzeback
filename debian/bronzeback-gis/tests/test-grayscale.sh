#!/bin/bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
indexer=$script_dir/../bin/bronzeback-indexer
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT

export BRONZEBACK_INCOMING_DIR=$root/incoming
export BRONZEBACK_MANAGED_DIR=$root/managed
export BRONZEBACK_INDEX_DIR=$root/index
mkdir -p "$BRONZEBACK_INCOMING_DIR/orthoimagery" \
    "$BRONZEBACK_MANAGED_DIR/orthoimagery" "$BRONZEBACK_INDEX_DIR"

/usr/bin/python3 - "$BRONZEBACK_INCOMING_DIR/orthoimagery" <<'PY'
import os
import sys
import numpy as np
from osgeo import gdal, osr

gdal.UseExceptions()
osr.UseExceptions()
root = sys.argv[1]
srs = osr.SpatialReference()
srs.ImportFromEPSG(4326)
driver = gdal.GetDriverByName("GTiff")

def create(name, arrays, interpretations):
    ds = driver.Create(os.path.join(root, name), 512, 512, len(arrays), gdal.GDT_Byte)
    ds.SetGeoTransform((24, 0.0001, 0, 61, 0, -0.0001))
    ds.SetProjection(srs.ExportToWkt())
    for i, (array, interpretation) in enumerate(zip(arrays, interpretations), 1):
        band = ds.GetRasterBand(i)
        band.WriteArray(array)
        band.SetColorInterpretation(interpretation)
    ds = None

constant = lambda value: np.full((512, 512), value, dtype=np.uint8)
alpha = constant(255)
alpha[:, :256] = 0
create("rgba.tif", [constant(200), constant(50), constant(100), alpha],
       [gdal.GCI_RedBand, gdal.GCI_GreenBand, gdal.GCI_BlueBand, gdal.GCI_AlphaBand])
create("gray.tif", [constant(42)], [gdal.GCI_GrayIndex])
ds = driver.Create(os.path.join(root, "palette.tif"), 512, 512, 1, gdal.GDT_Byte)
ds.SetGeoTransform((24, 0.0001, 0, 61, 0, -0.0001))
ds.SetProjection(srs.ExportToWkt())
palette = gdal.ColorTable()
palette.SetColorEntry(1, (200, 50, 100, 255))
ds.GetRasterBand(1).SetRasterColorTable(palette)
ds.GetRasterBand(1).WriteArray(constant(1))
ds = None
nodata = constant(100)
nodata[:, :256] = 0
create("nodata.tif", [nodata, nodata, nodata],
       [gdal.GCI_RedBand, gdal.GCI_GreenBand, gdal.GCI_BlueBand])
ds = gdal.Open(os.path.join(root, "nodata.tif"), gdal.GA_Update)
for i in range(1, 4):
    ds.GetRasterBand(i).SetNoDataValue(0)
ds = None
rng = np.random.default_rng(42)
create("noise.tif", [rng.integers(0, 256, (512, 512), dtype=np.uint8) for _ in range(3)],
       [gdal.GCI_RedBand, gdal.GCI_GreenBand, gdal.GCI_BlueBand])
PY

bash "$indexer" --once
rgba=$BRONZEBACK_MANAGED_DIR/orthoimagery/rgba.tif.tif
gray=$BRONZEBACK_MANAGED_DIR/orthoimagery/gray.tif.tif
nodata=$BRONZEBACK_MANAGED_DIR/orthoimagery/nodata.tif.tif
palette=$BRONZEBACK_MANAGED_DIR/orthoimagery/palette.tif.tif
noise=$BRONZEBACK_MANAGED_DIR/orthoimagery/noise.tif.tif
gdalinfo "$noise" | grep -q 'JPEG_QUALITY=70'
size70=$(stat -c %s "$noise")

/usr/bin/python3 - "$rgba" "$gray" "$nodata" "$palette" <<'PY'
import sys
from osgeo import gdal

gdal.UseExceptions()
rgba, gray, nodata, palette = (gdal.Open(path) for path in sys.argv[1:])
assert rgba.RasterCount == gray.RasterCount == nodata.RasterCount == palette.RasterCount == 1
band = rgba.GetRasterBand(1)
assert abs(int(band.ReadAsArray(400, 200, 1, 1)[0, 0]) - 101) <= 2
mask = band.GetMaskBand()
assert mask.ReadAsArray(50, 200, 1, 1)[0, 0] == 0
assert mask.ReadAsArray(400, 200, 1, 1)[0, 0] == 255
assert abs(int(palette.GetRasterBand(1).ReadAsArray(200, 200, 1, 1)[0, 0]) - 101) <= 2
assert int(gray.GetRasterBand(1).ReadAsArray(200, 200, 1, 1)[0, 0]) == 42
mask = nodata.GetRasterBand(1).GetMaskBand()
assert mask.ReadAsArray(50, 200, 1, 1)[0, 0] == 0
assert mask.ReadAsArray(400, 200, 1, 1)[0, 0] == 255
PY

if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_JPEG_QUALITY=30 \
    bash "$indexer" >"$root/stdout" 2>"$root/stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
grep -q 'COG settings changed' "$root/stdout"
gdalinfo "$noise" | grep -q 'JPEG_QUALITY=30'
[[ $(stat -c %s "$noise") -lt $size70 ]]
for quality in 0 101 invalid; do
    if BRONZEBACK_JPEG_QUALITY=$quality bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"; then
        printf 'Invalid JPEG quality was accepted: %s\n' "$quality" >&2
        exit 1
    fi
    grep -q 'JPEG quality must be an integer from 1 to 100' "$root/stderr"
done

if BRONZEBACK_COMPRESSION=WEBP bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"; then
    printf 'WEBP unexpectedly accepted for single-band COGs\n' >&2
    exit 1
fi
grep -q 'WEBP compression does not support single-band COGs' "$root/stderr"

gdal_create -q -of GTiff -ot UInt16 -outsize 128 128 -bands 1 -burn 1000 \
    -a_srs EPSG:4326 -a_ullr 24 61 25 60 \
    "$BRONZEBACK_INCOMING_DIR/orthoimagery/uint16.tif"
BRONZEBACK_COMPRESSION=DEFLATE bash "$indexer" --once
uint16=$BRONZEBACK_MANAGED_DIR/orthoimagery/uint16.tif.tif
gdalinfo -stats "$uint16" >"$root/uint16-info"
grep -q 'COMPRESSION=DEFLATE' "$root/uint16-info"
grep -q 'Type=UInt16, ColorInterp=Gray' "$root/uint16-info"
grep -q 'STATISTICS_MEAN=1000' "$root/uint16-info"

printf 'PASS: grayscale luminance, masks, JPEG quality and cache invalidation\n'
