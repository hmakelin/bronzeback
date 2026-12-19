# Changelog

## 1.0.1 - 2026-12-19

- Made model resolution and video framerate configurable in Compose.
- Fixed the outdated ArduCopter reference in the Compose documentation.

## 1.0.0 - 2026-12-09

Initial public release of Bronzeback.

- Visual positioning pipeline using MAVLink telemetry, a camera feed, local
  orthoimagery, and MatchAnything ELoFTR.
- Local GIS indexing with WGS84 Cloud Optimized GeoTIFFs and a GDAL GTI catalog.
- Compose services for map download, model preparation, ArduPilot simulation,
  and RTP/JPEG match visualization.
- Flat zero-height plane for positioning; no terrain elevation or clearance
  reference is provided.