# Compose services

## Core

The `core` service installs `bronzeback-core` and runs the full visual
positioning pipeline. It reads the host v4l2loopback camera, transforms it to a
north-aligned nadir view, fetches orthoimagery from the `gis` service's local
GTI catalog, and runs the MatchAnything matcher against a flat zero-height plane.
The image downloads and verifies the amd64 or arm64 mavstream v1.1.1 and
geostream v1.0.0 Debian release packages during its build.

Create the host device and start GIS and core:

```sh
sudo modprobe v4l2loopback video_nr=10 exclusive_caps=1
docker compose -f compose/docker-compose.yaml up --build core
```

The default device is `/dev/video10`. It is mounted into both `ardupilot`,
which produces the simulated camera stream, and `core`, which consumes it.
Set `BRONZEBACK_VIDEO_DEVICE` to mount a different host device at
`/dev/video10` in both containers. The checkpoint downloader and model preparation
service generate the default ONNX model on first startup and store it in the
`matchanything-model` Docker volume. Core waits for preparation to succeed and
mounts the volume read-only at `/opt/bronzeback/models`, separately from the GIS
data. Subsequent startups reuse the generated model unless the checkpoint changes.
The first export runs on CPU and may take time.
Core mounts the same `bronzeback-data` Docker volume read-only at
`/var/lib/bronzeback`, so absolute paths stored in the catalogs resolve in both
containers. The downloader and GIS service prepare the imagery catalog before
core starts. Bronzeback does not provide terrain clearance or an elevation
reference; see the [core warning](../debian/bronzeback-core/README.md).
Restart core after catalog or raster changes, because GDAL keeps its datasets open.

Set `BRONZEBACK_FRAMERATE` to change the core input frame rate; it defaults
to `5/1`. For example, to run at one frame per second and recreate only core:

```sh
BRONZEBACK_FRAMERATE=1/1 docker compose -f compose/docker-compose.yaml up -d --no-deps core
```

Set it in Compose's `.env` file to retain it for subsequent Compose commands.

On constrained systems such as a 1 GB DietPi, the core container defaults to a
`512m` memory limit and a `200m` reservation. Override these with
`BRONZEBACK_CORE_MEMORY_LIMIT` and `BRONZEBACK_CORE_MEMORY_RESERVATION` in
Compose's `.env` file if the host has more memory or the matcher needs it.
The core container is also capped at 4 CPUs by default; override this with
`BRONZEBACK_CORE_CPUS` if the host has a different CPU count.

Core uses host networking so its two GStreamer sources can receive MAVLink UDP
telemetry directly. Forward attitude messages to port 14550 and
`GLOBAL_POSITION_INT` messages to port 14551. Matcher position estimates are
sent to `127.0.0.1:14552` by default. These settings can be overridden with the
variables documented in `/etc/default/bronzeback-core`.
The `ardupilot` service publishes UDP port 14552 on host loopback. MAVProxy
listens on that port inside the container and forwards received MAVLink
messages to SITL over its existing master connection. Replies, including
command acknowledgments, return to the sender's UDP socket. The existing
telemetry outputs on ports 14550 and 14551 are unchanged.

After changing this routing, rebuild and recreate the SITL service:

```sh
docker compose -f compose/docker-compose.yaml up -d --build ardupilot
```

This restarts the simulated vehicle. The routing delivers the matcher's
`MAV_CMD_EXTERNAL_POSITION_ESTIMATE` commands; it does not change their
position-reset semantics or configure continuous external-navigation aiding.

The default core calibration matches the Compose SITL camera's 640 by 480
video, 90-degree horizontal FOV, and 90-degree body-frame mount yaw. If those
camera settings change, update the core intrinsics and mount rotation as
described in the [core documentation](../debian/bronzeback-core/README.md).

## Matches Viewer

The `matches-viewer` service displays the core's local RTP/JPEG visualization.
It uses host networking to receive UDP port 5600, or the port specified by
`BRONZEBACK_VISUALIZATION_PORT`. The visualization must be enabled and sent to
the local host. The viewer waits for GIS preparation before starting. Start it
with:

```sh
docker compose -f compose/docker-compose.yaml up -d --build matches-viewer
```

The viewer requires a local X11 display, including Xwayland. It mounts the X11
socket and the host's Xauthority file read-only, using `DISPLAY` and
`XAUTHORITY` from the environment. If `XAUTHORITY` is unset, it uses
`$HOME/.Xauthority`; that file must exist and contain the display's cookie.
This normally avoids an `xhost` change for the viewer. The cookie grants access
to the X session; mounting only the socket does not provide authorization.
The separate ArduPilot service has its own X11 access requirements below.

## GIS

The `download-maps` service downloads the shared Google Drive folder into the
`bronzeback-data` Docker volume. The folder and its files must be accessible to
anyone with the link and contain at least one georeferenced JP2 image. Folder
contents, including subdirectories and sidecar files, are placed under
`incoming/orthoimagery`. Subsequent startups reuse the maps in the volume without
downloading them again. A failed or empty download retains the previous tree.

The `gis` service converts the downloaded rasters to managed COGs and a local
GTI catalog. Core, ArduPilot, and the matches viewer wait for GIS to finish
converting and indexing the imagery successfully. The first preparation can
take a long time; subsequent starts reuse current COGs. Follow progress with:

```sh
docker compose -f compose/docker-compose.yaml logs -f gis
```

The managed COGs contain one grayscale band and default to JPEG quality 70.
Byte-valued grayscale is quantized to 4 bits (16 levels) before compression by
default. Set `BRONZEBACK_COLOR_BITS` in Compose's `.env` to an integer from 1
to 8; `8` preserves all 256 byte levels. Non-byte data is unchanged. This
changes pixel values, not the COG band type, and JPEG compression or overview
resampling may introduce intermediate values. Quantization can cause banding
and may increase JPEG size; matching accuracy has not been validated. Changing
this setting rebuilds COGs on the next GIS startup.
Set `BRONZEBACK_JPEG_QUALITY` to an integer from 1 to 100 in Compose's `.env`
file to adjust the size/quality tradeoff, then recreate GIS. You can also set
`BRONZEBACK_COMPRESSION` to another GDAL COG compression method, such as
`DEFLATE`; the quality setting applies only to JPEG. WEBP does not support
single-band COGs. Changing these
settings rebuilds the managed COGs on the next GIS startup. JPEG is lossy and
requires byte-valued imagery. Set `BRONZEBACK_OVERVIEW_FACTOR` in Compose's
`.env` to an integer from 2 to 1024 to control the reduction between COG
overview levels. The default is 4; 2 restores the previous pyramid. For large
images, the overview pixel area is approximately 7% of the full-resolution
area at factor 4, versus 33% at factor 2; actual disk usage varies. Larger
factors can affect intermediate-resolution reads. Changing the setting
rebuilds COGs on the next GIS startup and conversion needs temporary space
for a lossless full-resolution intermediate and its overviews.
Set `BRONZEBACK_DOWNSCALE_FACTOR` in Compose's
`.env` to an integer from 1 to 1024 (default 1) to reduce image dimensions
before compression; for example, 2 approximately halves each dimension.
Downscaling uses average resampling and conservatively masks any output pixel
with an invalid contributing source pixel. Changing the factor also rebuilds
COGs on the next GIS startup. COGs retain the source CRS and footprint; GDAL may
reproject tiles on demand when querying the WGS84 catalog. Matching accuracy at
reduced resolution has not been validated.

Start the GIS dependency chain with:

```sh
docker compose -f compose/docker-compose.yaml up --build -d gis
```

To enable optional PNG class masking, use the additional Compose file:

```sh
BRONZEBACK_MASK_PNG_DIR=/home/hmakelin/workspace/espoomaps/pngs \
docker compose -f compose/docker-compose.yaml -f compose/gis-mask.yaml up --build -d gis
```

This mounts the host maps read-only. Exact class colors default to
`#ffffff,#caedfb,#fffcd6` (forest, water and fields for these NLS maps); configure
`BRONZEBACK_MASK_COLORS` for other maps and `BRONZEBACK_MASK_BUFFER_METRES`
for the boundary buffer (default 50 m). Pixels are excluded only when their
padded PNG neighborhood is one uniform selected class; road and shoreline
boundaries, including transitions between forest, water and fields, are retained conservatively. PNGs must share the corresponding source raster's
name, dimensions, extent, and orientation. Missing PNGs log a warning and
leave imagery intact. Restart GIS after PNG changes.
See [PNG masking details](../debian/bronzeback-gis/README.md#optional-png-class-masking).

The named volume persists across `docker compose down` and is deleted by
`docker compose down --volumes`. The former `BRONZEBACK_DATA_DIR` bind mount is
no longer used; existing files on the host are not moved or deleted.
To download updates from the Drive folder, refresh the maps, recreate GIS so it
watches the new incoming tree, then restart core to reopen the updated catalogs:

```sh
docker compose -f compose/docker-compose.yaml run --rm download-maps --refresh
docker compose -f compose/docker-compose.yaml up -d --wait --force-recreate gis
docker compose -f compose/docker-compose.yaml restart core
```

## MatchAnything ELoFTR ONNX export

The one-shot `matchanything-ckpt-download` service downloads the checkpoint
into the `matchanything-checkpoint` named Docker volume. It uses a
[public mirror](https://huggingface.co/stevenbucaille/matchanything_eloftr/tree/9572ad7aad84de82bd3cbf3d5f2ad231f0dbf6e5)
pinned to a revision, with SHA-256
`b394fd368488e5e3136906daac825fadd3dd5376755dcdf5cb6ede0de20f6e7e`. Cached files are checksum-verified on each run; downloads are validated before atomic replacement, and failed
downloads leave the existing file intact.

The `matchanything-model-prepare` service converts that checkpoint into the default
model on first startup. The optional `matchanything-onnx-export` service can also
convert it into a
**complete, self-contained ONNX model**:
network graph plus trained parameters, not just another weights file.
It fetches a pinned MatchAnything ELoFTR implementation at image-build time and
strictly checks that the supplied checkpoint matches that architecture.
No SuperPoint code or weights are downloaded. The volume is mounted
read-only in the exporter and no checkpoint is copied into either image. Conversion runs
offline on CPU; no GPU or CUDA setup is required.

From the repository root (no local checkpoint file is required):

```sh
mkdir -p compose/models
docker compose -f compose/docker-compose.yaml build matchanything-ckpt-download matchanything-onnx-export
docker compose -f compose/docker-compose.yaml run --rm \
  --user "$(id -u):$(id -g)" matchanything-onnx-export
```

The output is `compose/models/matchanything_eloftr.onnx`. The export is
validated with the ONNX checker and ONNX Runtime's CPU provider against the
original PyTorch model on identical, translated, unrelated, and blank image
pairs. Correspondence counts must agree; pixel coordinates allow a one-pixel
fine-window argmax difference, and confidence is checked separately with
`rtol=0.002, atol=0.0001`. Failed conversion or validation exits nonzero and
does not replace a previously working model.

The Compose-prepared model defaults to 384 by 288 pixels and accepts two
grayscale FP32 tensors, `image0` and `image1`, both shaped `[1, 1, 288, 384]`,
with pixel values in `[0, 1]`. The core's matcher resizes its input frames to
the model size. It returns:

| Output | Shape | Meaning |
|--------|-------|---------|
| `keypoints0` | `[N, 2]` | `(x, y)` pixel coordinates in `image0` |
| `keypoints1` | `[N, 2]` | Corresponding pixel coordinates in `image1` |
| `confidence` | `[N]` | Match confidence |

`N` is dynamic, including zero. Batch size is one; input spatial dimensions
are fixed per exported model. Resize or pad images before inference and map
returned keypoints back to the original images before geospatial lookup/PnP.
To change the Compose-prepared model resolution, set
`MATCHANYTHING_MODEL_WIDTH` and `MATCHANYTHING_MODEL_HEIGHT` in Compose's
`.env` file or the shell. Both must be multiples of 32 between 64 and 2048.
For example, to restore the previous 640 by 480 model and recreate core and
its dependencies:

```sh
MATCHANYTHING_MODEL_WIDTH=640 MATCHANYTHING_MODEL_HEIGHT=480 \
  docker compose -f compose/docker-compose.yaml up -d --force-recreate core
```

Changing either dimension or the checkpoint causes model preparation to
re-export and validate the model. Recreate core to load the new model; a
running core does not reload it automatically. Keep the settings in `.env`
for subsequent Compose commands. Smaller models may reduce resource use but
can also reduce match quality; verify positioning with your imagery.

The optional manual exporter still defaults to 640 by 480. To export another
resolution, specify dimensions divisible by 32:

```sh
docker compose -f compose/docker-compose.yaml run --rm \
  --user "$(id -u):$(id -g)" matchanything-onnx-export \
  --checkpoint /input/model.ckpt \
  --output /output/matchanything_eloftr_768x1024.onnx \
  --height 768 --width 1024
```

Set both `MATCHANYTHING_CHECKPOINT_URL` and `MATCHANYTHING_CHECKPOINT_SHA256`
to download another compatible checkpoint over HTTPS. Set
`MATCHANYTHING_OUTPUT_DIR` to use a different output directory; that bind-mount
path must already exist. The manual exporter uses the `export` profile and is
excluded from normal startup; run it explicitly as above to start its downloader
dependency automatically. To use a custom ONNX model with core, override its
`/opt/bronzeback/models` volume in a Compose override file.

The checkpoint and default model volumes survive container removal and
`docker compose down`, but are deleted by `docker compose down --volumes`.
Download the checkpoint without
exporting by running:

```sh
docker compose -f compose/docker-compose.yaml run --rm matchanything-ckpt-download
```

This is an image-to-correspondences ELoFTR model, **not** a SIFT-feature
LightGlue export; their input/output interfaces are different.
Checkpoints and generated ONNX files are ignored by Git.

## ArduPilot SITL

The `ardupilot` service builds ArduPlane SITL from the pinned ArduPilot
release on Debian Trixie and starts a simulated quadplane. It
opens the MAVProxy console and map on the host X11 display and sends MAVLink
UDP packets to port 14550 on the host for another ground-control station. The
flight controller runs in the service process tree and writes its diagnostics
to the Compose logs instead of opening a separate terminal window. MAVProxy
runs in daemon mode so a detached Compose service does not interpret closed
standard input as a request to quit; its X11 console and map remain enabled.

Allow the container user to connect to X11, then build and start the service:

```sh
xhost +si:localuser:"$(id -un)"
ARDUPILOT_UID="$(id -u)" ARDUPILOT_GID="$(id -g)" \
  docker compose -f compose/docker-compose.yaml up --build ardupilot
```

Revoke access after stopping the service:

```sh
xhost -si:localuser:"$(id -un)"
```

Set `DISPLAY` if the display is not `:0`. Set `ARDUPILOT_REF` to build a
different ArduPilot tag.

Set `SIM_VEHICLE_CUSTOM_LOCATION` to configure the starting location, in
`latitude,longitude,altitude,heading` format (degrees, degrees, metres above
sea level, degrees). The default is the Keilaniemi (Espoo) launch site:
`60.169500599595246,24.83044764433049,1,0`. For example:

```sh
SIM_VEHICLE_CUSTOM_LOCATION="60.1700,24.8300,10,90" \
  docker compose -f compose/docker-compose.yaml up -d --build ardupilot
```

It can also be set in Compose's `.env` file. Changing it recreates the service
and restarts the simulated vehicle; rebuild once to install the updated
entrypoint. Empty or unset values use the default location.

Extra arguments are passed to `sim_vehicle.py`; for example, this starts a
conventional fixed-wing plane instead of the default quadplane:

```sh
docker compose -f compose/docker-compose.yaml run --rm ardupilot \
  --frame plane
```

The named `ardupilot-state` volume preserves parameters and logs between
starts. A host ground-control station such as Mission Planner can listen for
the MAVLink stream on UDP port 14550. SITL enables and selects EKF3 using the
parameter file bundled in the image because the matcher publishes `MAV_CMD_EXTERNAL_POSITION_ESTIMATE` (43003) which is supported only by EKF3.

The service automatically waits for SITL readiness, selects GUIDED mode, arms,
and takes off to 100 metres. Set `ARDUPILOT_TAKEOFF_ALTITUDE` to change the
relative takeoff altitude, or set `ARDUPILOT_AUTO_TAKEOFF=false` to retain
manual startup. The helper retries arming while ArduPilot completes its startup
checks and reports progress in the service logs. It also sets `RC7_OPTION=0`
because the persistent state volume can retain a motor-interlock mapping that
causes ArduPlane to reject takeoff while RC7 is low.
