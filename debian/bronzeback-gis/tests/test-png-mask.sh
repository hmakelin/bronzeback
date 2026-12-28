#!/bin/bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
indexer=$script_dir/../bin/bronzeback-indexer
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export BRONZEBACK_INCOMING_DIR=$root/incoming
export BRONZEBACK_MANAGED_DIR=$root/managed
export BRONZEBACK_INDEX_DIR=$root/index
export BRONZEBACK_MASK_PNG_DIR=$root/pngs
export BRONZEBACK_MASK_BUFFER_METRES=2
export BRONZEBACK_BLOCK_SIZE=32
export BRONZEBACK_DOWNSCALE_FACTOR=2
export BRONZEBACK_COLOR_BITS=8
export BRONZEBACK_COMPRESSION=DEFLATE
mkdir -p "$root/incoming/orthoimagery" "$root/managed/orthoimagery" "$root/index" "$root/pngs"

/usr/bin/python3 - "$root" <<'PY'
import sys
from pathlib import Path
import numpy as np
from osgeo import gdal, osr

gdal.UseExceptions()
root = Path(sys.argv[1])
srs = osr.SpatialReference()
srs.ImportFromEPSG(3067)
source = gdal.GetDriverByName("GTiff").Create(
    str(root / "incoming/orthoimagery/map.tif"), 512, 512, 1, gdal.GDT_Byte)
source.SetProjection(srs.ExportToWkt())
source.SetGeoTransform((374000, 0.5, 0, 6678000, 0, -0.5))
band = source.GetRasterBand(1)
band.Fill(80)
band.CreateMaskBand(gdal.GMF_PER_DATASET)
band.GetMaskBand().Fill(255)
band.GetMaskBand().WriteArray(np.zeros((16, 16), dtype=np.uint8), 0, 0)
source = None
png = gdal.GetDriverByName("MEM").Create("", 512, 512, 1, gdal.GDT_Byte)
table = gdal.ColorTable()
for i, color in enumerate([(255,255,255,255), (202,237,251,255),
                           (0,0,0,255), (255,252,214,255)]):
    table.SetColorEntry(i, color)
png.GetRasterBand(1).SetColorTable(table)
classes = np.zeros((512, 512), dtype=np.uint8)
classes[:, 256:] = 1
classes[192:196, :] = 2
classes[320:, :] = 3
png.GetRasterBand(1).WriteArray(classes)
gdal.GetDriverByName("PNG").CreateCopy(str(root / "pngs/map.png"), png)
PY

bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"
grep -q 'PNG masking:.*pixels excluded' "$root/stdout"
cog=$root/managed/orthoimagery/map.tif.tif
/usr/bin/python3 - "$cog" <<'PY'
import sys
import numpy as np
from osgeo import gdal

gdal.UseExceptions()
ds = gdal.Open(sys.argv[1])
assert (ds.RasterXSize, ds.RasterYSize) == (256, 256)
assert ds.GetGeoTransform() == (374000, 1, 0, 6678000, 0, -1)
band = ds.GetRasterBand(1)
pixels = band.ReadAsArray()
mask = band.GetMaskBand().ReadAsArray()
assert np.all(pixels[32:64, 32:64] == 0)
assert np.all(mask[32:64, 32:64] == 0)
assert np.all(mask[32:64, 160:192] == 0)
assert mask[50, 1] == 255 and mask[50, 2] == 0  # PNG boundary buffer.
assert mask[50, 127] == 255 and mask[50, 128] == 255  # Class boundary.
assert np.all(mask[40:60, 126:130] == 255)  # Both sides of forest/water boundary.
assert np.all(pixels[40:60, 126:130] == 80)
assert mask[50, 125] == 0 and mask[50, 130] == 0
assert mask[50, 120] == 0 and mask[50, 135] == 0
assert np.all(mask[94:100, :] == 255)  # Road and 2 m padding.
assert mask[93, 50] == 0 and mask[100, 50] == 0
assert mask[200, 50] == 0 and mask[200, 180] == 0  # Field interior.
assert np.all(mask[158:162, 40:90] == 255)  # Forest/field boundary and buffer.
assert np.all(mask[158:162, 160:210] == 255)  # Water/field boundary and buffer.
assert mask[157, 50] == 0 and mask[162, 50] == 0
assert mask[157, 180] == 0 and mask[162, 180] == 0
assert mask[0, 0] == 0  # Existing invalid pixels remain invalid.
assert band.GetOverviewCount() == 2
assert band.GetMaskBand().GetOverviewCount() == 2
PY

cp "$cog" "$root/chunk32.tif"
BRONZEBACK_BLOCK_SIZE=64 bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"
/usr/bin/python3 - "$root/chunk32.tif" "$cog" <<'PY'
import sys
import numpy as np
from osgeo import gdal
gdal.UseExceptions()
first, second = [gdal.Open(path) for path in sys.argv[1:]]
assert np.array_equal(first.ReadAsArray(), second.ReadAsArray())
assert np.array_equal(first.GetRasterBand(1).GetMaskBand().ReadAsArray(),
                      second.GetRasterBand(1).GetMaskBand().ReadAsArray())
PY

config=$(<"$root/index/.cog-config-sha256")
BRONZEBACK_MASK_COLORS='#ffffff,#caedfb' bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"
[[ $(<"$root/index/.cog-config-sha256") != "$config" ]]
/usr/bin/python3 - "$cog" <<'PY'
import sys
from osgeo import gdal
gdal.UseExceptions()
dataset = gdal.Open(sys.argv[1])
mask = dataset.GetRasterBand(1).GetMaskBand().ReadAsArray()
assert mask[200, 50] == 255 and mask[200, 180] == 255
assert mask[50, 50] == 0 and mask[50, 180] == 0
PY

config=$(<"$root/index/.cog-config-sha256")
BRONZEBACK_MASK_COLORS='#caedfb' bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"
[[ $(<"$root/index/.cog-config-sha256") != "$config" ]]
/usr/bin/python3 - "$cog" <<'PY'
import sys
from osgeo import gdal
gdal.UseExceptions()
ds = gdal.Open(sys.argv[1])
assert ds.GetRasterBand(1).GetMaskBand().ReadAsArray()[50, 50] == 255
assert ds.GetRasterBand(1).GetMaskBand().ReadAsArray()[50, 170] == 0
PY

rm "$root/pngs/map.png"
bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"
grep -q 'warning: no mask PNG' "$root/stderr"
/usr/bin/python3 - "$cog" <<'PY'
import sys
from osgeo import gdal
gdal.UseExceptions()
ds = gdal.Open(sys.argv[1])
assert ds.ReadAsArray()[50, 50] == 80
assert ds.GetRasterBand(1).GetMaskBand().ReadAsArray()[50, 50] == 255
PY

for colors in white '#ffff' '#ffffff,garbage'; do
    if BRONZEBACK_MASK_COLORS=$colors bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"; then
        printf 'Invalid mask colors accepted\n' >&2
        exit 1
    fi
    grep -q 'mask colors must' "$root/stderr"
done

config=$(<"$root/index/.cog-config-sha256")
/usr/bin/python3 - "$root/pngs/map.png" <<'PY'
import sys
from osgeo import gdal
gdal.UseExceptions()
ds = gdal.GetDriverByName("MEM").Create("", 512, 512, 4, gdal.GDT_Byte)
for i in range(1, 4):
    ds.GetRasterBand(i).Fill(255)
ds.GetRasterBand(4).Fill(0)
gdal.GetDriverByName("PNG").CreateCopy(sys.argv[1], ds)
PY
bash "$indexer" --once >"$root/stdout" 2>"$root/stderr"
[[ $(<"$root/index/.cog-config-sha256") != "$config" ]]
grep -q 'PNG masking: 0 pixels excluded' "$root/stdout"

/usr/bin/python3 - "$root/pngs/map.png" <<'PY'
import sys
from osgeo import gdal
gdal.UseExceptions()
ds = gdal.GetDriverByName("MEM").Create("", 32, 32, 3, gdal.GDT_Byte)
gdal.GetDriverByName("PNG").CreateCopy(sys.argv[1], ds)
PY
inode=$(stat -c %i "$cog")
if BRONZEBACK_INOTIFYWAIT=/bin/true bash "$indexer" >"$root/stdout" 2>"$root/stderr"; then
    printf 'Stopped watcher unexpectedly succeeded\n' >&2
    exit 1
fi
grep -q 'COG settings changed' "$root/stdout"
grep -q 'mask PNG dimensions must match source' "$root/stderr"
[[ $(stat -c %i "$cog") == "$inode" ]]
printf 'PASS: PNG class masks, buffers, original masks, settings, and missing maps\n'
