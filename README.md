# Bronzeback

https://github.com/user-attachments/assets/595cffb4-8b23-487e-9500-226ddc88a1b4

> **Warning:** Bronzeback does not provide an elevation reference or terrain
> clearance. Use an independent solution, such as a properly configured
> ArduPilot terrain-following feature. Bronzeback assumes a flat zero-height
> surface.

Bronzeback is an application demonstrating georeferenced visual global
positioning using the [mavstream](https://github.com/hmakelin/mavstream) and [geostream](https://github.com/hmakelin/geostream) GStreamer plugins. The core application runs as a single configurable GStreamer pipeline.

## Quick Start

On Linux, install Docker with Compose, `v4l2loopback`, and `xhost`. An X11 or
Xwayland session with an accessible Xauthority file is required for the
simulator and matches viewer.

```sh
git clone https://github.com/hmakelin/bronzeback.git
cd bronzeback
sudo modprobe v4l2loopback video_nr=10 exclusive_caps=1
xhost +si:localuser:"$(id -un)"
ARDUPILOT_UID="$(id -u)" ARDUPILOT_GID="$(id -g)" \
  docker compose -f compose/docker-compose.yaml up --build
```

The first startup can take a long time: it builds the images, downloads the
model checkpoint and maps, exports the ONNX model, and converts the maps to
Cloud Optimized GeoTIFFs (COGs). The simulator, core, and viewer wait for GIS
preparation to finish. Later startups reuse the downloaded maps and model.
See the [Compose documentation](compose/README.md) for setup and troubleshooting.

## Components

- [`bronzeback-gis`](debian/bronzeback-gis/): Debian package for managed rasters
  and local GDAL GTI catalogs.
- [`bronzeback-core`](debian/bronzeback-core/): visual positioning pipeline.
- [mavstream](https://github.com/hmakelin/mavstream): MAVLink transport and camera warping.
- [geostream](https://github.com/hmakelin/geostream): geospatial GStreamer processing and matching.
- [`compose/`](compose/): GIS, MatchAnything export, and ArduPilot SITL
  services.

## Build

The top-level Makefile lists components and builds Debian packages:

```sh
make list
make build
```

Compose images are managed separately:

```sh
make -C compose config
make -C compose build
make -C compose up
```

Package-specific prerequisites and instructions are in each component's
README.

### GStreamer plugins

The mavstream and geostream packages replace the retired
`bronzeback-gstreamer-plugins` package. On existing installations, remove the
old package before installing the replacements:

```sh
sudo apt remove bronzeback-gstreamer-plugins
```

On Debian Trixie, download the packages for your architecture from the
[mavstream v1.1.1 release](https://github.com/hmakelin/mavstream/releases/tag/v1.1.1)
and the [geostream v1.0.0 release](https://github.com/hmakelin/geostream/releases/tag/v1.0.0),
then install them together with their dependencies:

```sh
sudo apt install ./gstreamer1.0-mavstream_1.1.1_*.deb \
  ./gstreamer1.0-geostream_1.0.0_*.deb gstreamer1.0-tools
```

Verify the installed elements with:

```sh
gst-inspect-1.0 mavgimbal
gst-inspect-1.0 georasterquery
gst-inspect-1.0 georeference
```

See the [geostream documentation](https://github.com/hmakelin/geostream/tree/v1.0.0) for model,
input-pad, timestamp, metadata and pose-output requirements.

## Documentation

- [Changelog](CHANGELOG.md)
- [Compose services](compose/README.md)
- [MatchAnything ELoFTR ONNX conversion](compose/README.md#matchanything-eloftr-onnx-export)
- [`bronzeback-gis` Debian package](debian/bronzeback-gis/README.md)
- [MAVLink GStreamer plugin](https://github.com/hmakelin/mavstream/tree/v1.1.1)
- [Geospatial GStreamer plugin](https://github.com/hmakelin/geostream/tree/v1.0.0)

## License

Source code is released under the [MIT license](LICENSE.md).
