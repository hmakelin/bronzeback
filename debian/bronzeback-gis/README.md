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
`0.299 * red + 0.587 * green + 0.114 * blue`; existing grayscale values are
preserved. Transparency and nodata are retained as a binary validity mask. The default COG compression is
lossy JPEG at quality 70. Set `BRONZEBACK_JPEG_QUALITY` to an integer from 1
to 100 to adjust the size/quality tradeoff. This setting also applies to JPEG
overviews. Set `BRONZEBACK_COMPRESSION=DEFLATE` for
lossless compression. JPEG requires byte-valued input; select an appropriate
lossless compression for other data types. WEBP does not support single-band
COGs. Unsupported band layouts fail conversion rather than silently discarding
bands. The original source rasters remain in the incoming directory.

At startup the service reconciles the complete source and generated trees,
reusing valid COGs that are newer than their sources. Missing, invalid, or
outdated COGs are converted again. Changes to COG conversion settings trigger
reconversion on restart. Existing COGs are also rebuilt if there is no recorded
conversion configuration, including on the first startup after upgrading.
Upgrading from reprojected COGs rebuilds them in their source CRS and grid.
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
differs. This may incur query-time resampling even though the COGs are not
reprojected during creation.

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
```
