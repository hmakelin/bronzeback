# bronzeback-core

> **Warning:** Bronzeback provides no elevation reference or terrain clearance.
> Use an independent solution, such as a properly configured ArduPilot
> terrain-following feature. The flat-plane approximation can degrade visual
> positioning where terrain elevation differs from zero.

This package installs `bronzeback-core.service`, which runs the complete
Bronzeback GStreamer pipeline:

- `/dev/video10` camera input through `mavgimbal`;
- local orthoimagery windows from `georasterquery`; and
- pose estimation through `georeference` and MAVLink output through `geo2mav`
  and `mavsink`.

The service depends on `gstreamer1.0-mavstream` and
`gstreamer1.0-geostream`. It also requires an
external MatchAnything ONNX model at
`/var/lib/bronzeback/models/matchanything_eloftr.onnx`. The model is not
included in this package.

Edit `/etc/default/bronzeback-core` to configure the device, model, calibration,
camera-to-body mount rotation, local GIS datasets, and MAVLink ports. The defaults
match the Compose Map3D downward camera with a 90-degree body-frame mount yaw,
640 by 480 video, and a 90-degree horizontal FOV. Its square-pixel focal
lengths are `fx=fy=320` pixels, giving a vertical FOV of about 73.74 degrees.
The principal point is at `(319.5, 239.5)`, the center in pixel coordinates;
different coordinates reflect the frame dimensions, not unequal pixel sizes.
The matching `camera-mount-yaw-deg` is 90 degrees in Bronzeback's camera
frame convention for the current ArduPlane camera mount.

If the video resolution, FOV, or mount changes, update the calibration and
mount settings to match. For square pixels, `fx = fy = width /
(2 * tan(horizontal_fov / 2))`; use calibrated values for physical cameras.
Existing `/etc/default/bronzeback-core` configuration files may retain their
old values after a package upgrade and should be checked explicitly.
The imagery default is the GIS GTI catalog at
`/var/lib/bronzeback/index/orthoimagery.gti.gpkg`. The catalog and all COGs
referenced by their absolute paths must be readable by the service. When GIS
and core are installed on the same host, add the `bronzeback` user to the
`bronzeback-gis` group and restart the service. GIS creates group-readable
managed COGs; reconcile older COGs by restarting `bronzeback-indexer`.

The pipeline uses `GLOBAL_POSITION_INT.alt` (mean-sea-level altitude in
metres) directly as height above a flat zero-height plane. This is not height
above ground: terrain elevation produces footprint and position errors, and
non-positive altitude cannot produce a footprint. The matcher receives a
packaged virtual zero-height raster because its DEM input is mandatory; no
terrain data is downloaded or used. Old `BRONZEBACK_DEM_DATASET` and
`BRONZEBACK_DEM_VERTICAL_DATUM` settings are ignored.
The launcher reads `/etc/default/bronzeback-core` even when other settings are
provided in its environment; explicitly provided `BRONZEBACK_*` environment
variables take precedence, including empty values.

The raster elements open datasets when the pipeline starts. Restart core after
the GIS indexer replaces a catalog or its source rasters to pick up changes.
An empty imagery directory has no catalog, so supply and index imagery before
starting core. Existing WMTS settings are no longer used.

The telemetry producer must forward attitude messages to the nadir port (14550
by default) and global-position messages to the map port (14551 by default).
Only `GLOBAL_POSITION_INT` is used for the footprint; home-relative altitude
and terrain altitude messages are not interpreted as MSL. `mavgimbal` uses
the latest received attitude, not a time-interpolated attitude.

By default, the matcher sends a side-by-side query/reference visualization as
RTP/JPEG to `127.0.0.1:5600`. View it with:

```sh
gst-launch-1.0 -v udpsrc port=5600 \
  caps='application/x-rtp,media=video,encoding-name=JPEG,payload=26' ! \
  rtpjpegdepay ! jpegdec ! videoconvert ! autovideosink
```

Configure the destination with `BRONZEBACK_VISUALIZATION_HOST` and
`BRONZEBACK_VISUALIZATION_PORT`, or set
`BRONZEBACK_VISUALIZATION_ENABLED=false` to disable it.

Build and install with:

```sh
dpkg-buildpackage -us -uc -b
sudo apt install ../bronzeback-core_1.0.0-1_all.deb
sudo systemctl enable --now bronzeback-core
```
