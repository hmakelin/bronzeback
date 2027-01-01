# bronzeback-gis

`bronzeback-gis` converts local georeferenced rasters into managed Cloud
Optimized GeoTIFFs in their original CRS and maintains a GDAL GTI GeoPackage imagery catalog. It requires GDAL 3.9
or newer with COG, GPKG, and GTI support.

The package provides no network services. Catalog and raster reads are performed
directly by local GDAL processes.

## Directory layout and ownership

| Path | Owner | Purpose |
|------|-------|---------|
| `/var/lib/bronzeback/incoming/orthoimagery` | `bronzeback-gis` | Imagery source files |
| `/var/lib/bronzeback/managed/orthoimagery` | `bronzeback-gis` | Generated imagery COGs |
| `/var/lib/bronzeback/index` | `bronzeback-gis` | Atomic imagery GTI catalog |

Managed COGs are group-readable by `bronzeback-gis`. To allow a local core
service to read the catalogs and their COGs, add its system user to that group
and restart core. Reconcile pre-existing COGs by restarting the indexer.

The source tree must be readable by the dedicated indexer user, which writes
the managed and index directories. Source paths are mirrored below
the corresponding managed directory, retaining the original extension:
`incoming/orthoimagery/area/map.jp2` becomes
`managed/orthoimagery/area/map.jp2.tif`.

## Configuration and operation

Edit `/etc/default/bronzeback` to change roots, catalog paths, debounce and
maximum-delay values, compression, block size, or additional GDAL index options.
Restart after changes:

```bash
sudo systemctl restart bronzeback-indexer
journalctl -fu bronzeback-indexer
```

Imagery is converted to a single grayscale band using
`0.299 * red + 0.587 * green + 0.114 * blue`. Transparency and nodata are
retained as a binary validity mask. The default COG compression is
lossy JPEG at quality 70. Set `BRONZEBACK_JPEG_QUALITY` to an integer from 1
to 100 to adjust the size/quality tradeoff. This setting also applies to JPEG
overviews. Set `BRONZEBACK_COMPRESSION=DEFLATE` for
lossless compression. JPEG requires byte-valued input; select an appropriate
lossless compression for other data types. WEBP does not support single-band
COGs. Unsupported band layouts fail conversion rather than silently discarding
bands. The original source rasters remain in the incoming directory.

Set `BRONZEBACK_OVERVIEW_FACTOR` to an integer from 2 to 1024 to control
the reduction between successive COG overview levels. The default, `4`,
produces levels at 1/4, 1/16, and so on of the original width and height;
set it to `2` for the previous pyramid. For large rasters, the uncompressed
overview pixel area is approximately 7% of the full-resolution image with
factor 4, versus 33% with factor 2. Actual file sizes depend on compression,
tile padding, masks, and image content. Larger factors may reduce quality or
increase work when reading at intermediate resolutions. Changing the factor
rebuilds managed COGs on the next service startup. Conversion requires
temporary space for a lossless full-resolution intermediate and its overviews.

Set `BRONZEBACK_COLOR_BITS` to an integer from 1 to 8 to quantize byte-valued
grayscale after downscaling and before compression. The default, `4`, maps
values to the nearest of 16 evenly spaced levels from 0 to 255; set it to `8`
to preserve all 256 byte levels. Other bit depths use 2^bits levels, rounded
to byte values. Non-byte grayscale data is left unchanged. This setting does
not change the stored COG band type: it remains Byte for byte input. Lossy JPEG
compression and overview resampling can introduce values between the selected
levels. Quantization may cause banding and can increase JPEG size; matching
accuracy has not been validated. Changing the setting rebuilds managed COGs on
the next service startup, including the first startup after upgrading.

Set `BRONZEBACK_DOWNSCALE_FACTOR` to an integer from 1 to 1024 to reduce
resolution before generating the COG. The default, `1`, keeps the native grid;
`2` produces approximately half the width and height, so a 0.5 m/pixel source
becomes approximately 1 m/pixel. Dimensions are rounded up independently,
and the geotransform is adjusted to preserve the exact source footprint and
CRS, including for rotated rasters. Grayscale pixels use average resampling
from the full-resolution source. A downscaled pixel is valid only when all
contributing source mask pixels are fully valid; partially valid pixels are
masked. This can reduce coverage near nodata or transparency boundaries.
Quality and localization effects have not been validated. Changing the factor
causes existing managed COGs to be rebuilt on the next service startup; the
original source files are not changed. Temporary disk space is needed during
conversion.

### Optional denoising

Set `BRONZEBACK_DENOISE=bilateral` to apply mild edge-preserving denoising
after grayscale conversion and downscaling, before quantization and PNG
masking. The default is `none`, preserving the existing conversion behavior.
Set `BRONZEBACK_DENOISE_STRENGTH=mild` (the default) or `heavy`:

| Strength | Diameter | Intensity sigma | Spatial sigma |
| --- | --- | --- | --- |
| mild | 7 pixels | 12 | 2 pixels |
| heavy | 13 pixels | 25 | 4 pixels |

For example, enable stronger filtering with:

```bash
BRONZEBACK_DENOISE=bilateral
BRONZEBACK_DENOISE_STRENGTH=heavy
```

Processing uses bounded overlapping blocks to avoid seams. Original validity
masks are retained; pixels within three pixels (mild) or six pixels (heavy)
of invalid data are left unchanged to avoid contamination from nodata.
Denoising requires byte-valued grayscale; other data types fail conversion
when it is enabled. It needs a lossless temporary raster and additional
processing time. Changing the mode or enabled strength rebuilds managed COGs
on startup. Strength has no effect on output or cache identity when denoising
is disabled. Heavy filtering can remove useful fine texture; inspect imagery
and validate matching before deployment.
Size savings depend on imagery; localization accuracy remains unvalidated.

### Optional PNG class masking

Set `BRONZEBACK_MASK_PNG_DIR` to enable experimental exclusion using
same-name PNG maps: `area.jp2` looks up `area.png` directly in that directory.
PNGs without georeferencing inherit the matching source's extent and
orientation; their dimensions must exactly match the source grid. The source
must use a projected CRS in metres. Paletted and RGB/RGBA PNGs are supported.

`BRONZEBACK_MASK_COLORS` is a comma-separated list of exact RGB hex codes
(default `#ffffff,#caedfb,#fffcd6`, forest, water and fields for the supplied
NLS maps).
Different maps require their own confirmed colors. An output pixel is
excluded only when its corresponding PNG section **and buffer**
are entirely one configured color, with no transparent pixels.
`BRONZEBACK_MASK_BUFFER_METRES` defaults to `50`. This conservative,
rectangular buffer preserves pixels near roads, class boundaries,
and PNG edges, including boundaries between selected classes such as forest
and water or fields. Other interior pixels are excluded even within mixed COG blocks;
the COG block size does not determine the exclusion geometry.

Excluded pixels are set to zero and made invalid in the existing raster mask
before overview generation and compression. Original invalid pixels remain
invalid. JPEG can introduce values near excluded boundaries; the validity
mask, rather than zero intensity, identifies exclusions. Missing PNGs produce
a warning and retain imagery; malformed or mismatched PNGs fail conversion
and preserve any previous COG. Masking is disabled when the directory is unset.
This scheme is not evidence that the excluded regions are unmatchable.

Restart after changing PNG content, directory, colors, or buffer. The service
hashes PNG contents at startup to trigger reconversion; it does not watch the
PNG directory for live changes. Sources are never modified. Additional
temporary lossless imagery is needed when blocks are excluded.

At startup the service reconciles the complete source and generated trees,
reusing valid COGs that are newer than their sources. Missing, invalid, or
outdated COGs are converted again. Changes to COG conversion settings trigger
reconversion on restart. Existing COGs are also rebuilt if there is no recorded
conversion configuration, including on the first startup after upgrading.
Upgrading from reprojected COGs rebuilds them in their source CRS and, by
default, their source grid.
The former `BRONZEBACK_ORTHO_RESAMPLING` and `BRONZEBACK_GDALWARP_ARGS`
settings no longer apply.
Thereafter it handles recursive create, completed-write, move, replacement,
and deletion events. Hidden files, common temporary/GDAL sidecars, directories,
unsupported datasets, and non-raster datasets are ignored. A source must have
a valid geotransform and CRS.

Every successful conversion is written to a same-directory temporary file,
validated as a tiled georeferenced COG, and atomically renamed. A failed conversion
leaves an earlier valid COG untouched. Catalogs are likewise staged, validated
through GDAL's GTI driver, and atomically replaced. An empty managed imagery
directory removes its catalog.

Place input rasters in the incoming directories. The Compose deployment downloads
them automatically; see the [Compose documentation](../../compose/README.md#gis).
Existing files in the former `/var/lib/bronzeback/webdav` tree are not moved or
deleted during upgrade; move them to `incoming` if needed.
Existing elevation files and catalogs from earlier versions are left untouched
but are no longer used.

## Direct local GDAL queries

The catalogs contain absolute `location` values, WGS84 footprints, and a
`src_srs` field:

The catalog uses WGS84; GDAL reprojects source tiles on demand when their CRS
differs. This may incur query-time resampling even though the COGs retain their
source CRS during creation.

```bash
gdalinfo /var/lib/bronzeback/index/orthoimagery.gti.gpkg

gdal_translate \
  -projwin 24.0 61.0 24.02 60.98 \
  -projwin_srs EPSG:4326 \
  /var/lib/bronzeback/index/orthoimagery.gti.gpkg imagery-window.tif
```

No map or tile endpoint is involved in these reads.

## Building and testing

```bash
cd debian/bronzeback-gis
dpkg-buildpackage -us -uc -b
tests/test-indexer.sh
tests/test-grayscale.sh
tests/test-color-depth.sh
bash tests/test-overviews.sh
bash tests/test-png-mask.sh
```
