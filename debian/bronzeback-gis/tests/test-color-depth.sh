#!/bin/bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
helper=$script_dir/../bin/bronzeback-grayscale-vrt
indexer=$script_dir/../bin/bronzeback-indexer
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT

export BRONZEBACK_INCOMING_DIR=$root/incoming
export BRONZEBACK_MANAGED_DIR=$root/managed
export BRONZEBACK_INDEX_DIR=$root/index
mkdir -p "$BRONZEBACK_INCOMING_DIR/orthoimagery" \
    "$BRONZEBACK_MANAGED_DIR/orthoimagery" "$BRONZEBACK_INDEX_DIR"
unset BRONZEBACK_COLOR_BITS

/usr/bin/python3 - "$BRONZEBACK_INCOMING_DIR/orthoimagery/ramp.tif" <<'PY'
import sys
import numpy as np
from osgeo import gdal, osr

gdal.UseExceptions()
dataset = gdal.GetDriverByName("GTiff").Create(sys.argv[1], 256, 256, 2, gdal.GDT_Byte)
dataset.SetGeoTransform((24, 0.0001, 0, 61, 0, -0.0001))
srs = osr.SpatialReference()
srs.ImportFromEPSG(4326)
dataset.SetProjection(srs.ExportToWkt())
dataset.GetRasterBand(1).SetColorInterpretation(gdal.GCI_GrayIndex)
dataset.GetRasterBand(1).WriteArray(np.tile(np.arange(256, dtype=np.uint8), (256, 1)))
alpha = np.full((256, 256), 255, dtype=np.uint8)
alpha[:, :32] = 0
dataset.GetRasterBand(2).SetColorInterpretation(gdal.GCI_AlphaBand)
dataset.GetRasterBand(2).WriteArray(alpha)
dataset = None
PY

for bits in 1 2 3 4 5 6 7 8; do
    stage=$root/stage-$bits
    mkdir "$stage"
    /usr/bin/python3 "$helper" "$BRONZEBACK_INCOMING_DIR/orthoimagery/ramp.tif" \
        "$stage/source.vrt" "$stage/grayscale.vrt" 1 "$bits"
    /usr/bin/python3 - "$stage/output.vrt" "$bits" <<'PY'
import sys
import numpy as np
from osgeo import gdal

gdal.UseExceptions()
dataset = gdal.Open(sys.argv[1])
bits = int(sys.argv[2])
values = np.arange(256, dtype=np.int64)
levels = (1 << bits) - 1
expected = (((values * levels * 2 + 255) // 510) * 510 + levels) // (2 * levels)
band = dataset.GetRasterBand(1)
actual = band.ReadAsArray()[128]
assert np.array_equal(actual, expected), (bits, actual, expected)
assert len(np.unique(actual)) == 1 << bits
assert np.array_equal(band.GetMaskBand().ReadAsArray()[128],
                      np.where(values < 32, 0, 255))
PY
done

stage=$root/downscaled
mkdir "$stage"
/usr/bin/python3 "$helper" "$BRONZEBACK_INCOMING_DIR/orthoimagery/ramp.tif" \
    "$stage/source.vrt" "$stage/grayscale.vrt" 2 4
/usr/bin/python3 - "$stage/output.vrt" <<'PY'
import sys
import numpy as np
from osgeo import gdal

gdal.UseExceptions()
dataset = gdal.Open(sys.argv[1])
assert (dataset.RasterXSize, dataset.RasterYSize) == (128, 128)
band = dataset.GetRasterBand(1)
assert set(np.unique(band.ReadAsArray())) <= set(range(0, 256, 17))
mask = band.GetMaskBand().ReadAsArray()
assert np.all(mask[:, :16] == 0) and np.all(mask[:, 16:] == 255)
PY

gdal_create -q -of GTiff -ot UInt16 -outsize 128 128 -bands 1 -burn 1000 \
    -a_srs EPSG:4326 -a_ullr 24 61 25 60 "$root/uint16.tif"
stage=$root/downscaled-uint16
mkdir "$stage"
/usr/bin/python3 "$helper" "$root/uint16.tif" \
    "$stage/source.vrt" "$stage/grayscale.vrt" 2 4
/usr/bin/python3 - "$stage/output.vrt" <<'PY'
import sys
from osgeo import gdal

gdal.UseExceptions()
dataset = gdal.Open(sys.argv[1])
assert (dataset.RasterXSize, dataset.RasterYSize) == (64, 64)
assert dataset.GetRasterBand(1).DataType == gdal.GDT_UInt16
assert int(dataset.ReadAsArray()[0, 0]) == 1000
PY

BRONZEBACK_COMPRESSION=DEFLATE bash "$indexer" --once
cog=$BRONZEBACK_MANAGED_DIR/orthoimagery/ramp.tif.tif
[[ -s $BRONZEBACK_INDEX_DIR/orthoimagery.gti.gpkg ]]
[[ -s $BRONZEBACK_INDEX_DIR/.cog-config-sha256 ]]
/usr/bin/python3 - "$cog" <<'PY'
import sys
import numpy as np
from osgeo import gdal

gdal.UseExceptions()
dataset = gdal.Open(sys.argv[1])
band = dataset.GetRasterBand(1)
assert set(np.unique(band.ReadAsArray())) <= set(range(0, 256, 17))
assert band.GetMaskBand().ReadAsArray()[128, 0] == 0
assert band.GetMaskBand().ReadAsArray()[128, 100] == 255
PY

inode=$(stat -c %i "$cog")
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_COMPRESSION=DEFLATE BRONZEBACK_COLOR_BITS=8 \
    bash "$indexer" >"$root/stdout" 2>"$root/stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
grep -q 'COG settings changed' "$root/stdout"
! grep -q 'FAILED' "$root/stderr"
[[ $(stat -c %i "$cog") != "$inode" ]]
/usr/bin/python3 - "$cog" <<'PY'
import sys
import numpy as np
from osgeo import gdal

gdal.UseExceptions()
band = gdal.Open(sys.argv[1]).ReadAsArray()
assert np.array_equal(band[128, 32:], np.arange(32, 256, dtype=np.uint8))
PY

inode=$(stat -c %i "$cog")
if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_COMPRESSION=DEFLATE BRONZEBACK_COLOR_BITS=8 \
    BRONZEBACK_GDALTRANSLATE=/bin/false bash "$indexer" >"$root/stdout" 2>"$root/stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
! grep -q 'COG settings changed' "$root/stdout"
[[ $(stat -c %i "$cog") == "$inode" ]]

for bits in 0 9 1.5 -1 invalid; do
    if BRONZEBACK_COLOR_BITS=$bits bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"; then
        printf 'Invalid color depth was accepted: %s\n' "$bits" >&2
        exit 1
    fi
    grep -q 'color bits must be an integer from 1 to 8' "$root/stderr"
done

for setting in bilateral:mild bilateral:heavy bilateral:mild none:mild; do
    mode=${setting%%:*}
    strength=${setting##*:}
    inode=$(stat -c %i "$cog")
    if BRONZEBACK_INOTIFYWAIT=/bin/true BRONZEBACK_COMPRESSION=DEFLATE \
        BRONZEBACK_DENOISE=$mode BRONZEBACK_DENOISE_STRENGTH=$strength \
        bash "$indexer" >"$root/stdout" 2>"$root/stderr"; then
        printf 'Stopped watcher unexpectedly succeeded\n' >&2
        exit 1
    fi
    grep -q 'COG settings changed' "$root/stdout"
    ! grep -q 'FAILED' "$root/stderr"
    [[ $(stat -c %i "$cog") != "$inode" ]]
done
if BRONZEBACK_DENOISE=invalid bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"; then
    printf 'Invalid denoising mode was accepted\n' >&2
    exit 1
fi
grep -q 'denoise must be none or bilateral' "$root/stderr"
if BRONZEBACK_DENOISE_STRENGTH=invalid bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"; then
    printf 'Invalid denoising strength was accepted\n' >&2
    exit 1
fi
grep -q 'denoise strength must be mild or heavy' "$root/stderr"

BRONZEBACK_COMPRESSION=JPEG bash "$indexer" --once
gdalinfo "$cog" | grep -q 'JPEG_QUALITY=70'
/usr/bin/python3 - "$cog" <<'PY'
import sys
import numpy as np
from osgeo import gdal

gdal.UseExceptions()
dataset = gdal.Open(sys.argv[1])
band = dataset.GetRasterBand(1)
actual = band.ReadAsArray().astype(np.int16)
expected = (((np.arange(256, dtype=np.int16) + 8) // 17) * 17)
assert np.mean(np.abs(actual[:, 32:] - expected[32:])) < 3
assert band.GetMaskBand().ReadAsArray()[128, 0] == 0
assert band.GetMaskBand().ReadAsArray()[128, 100] == 255
PY
printf 'PASS: color depth, masks, downscaling, defaults, and cache invalidation\n'
