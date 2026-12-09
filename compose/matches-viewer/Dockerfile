FROM debian:trixie-slim

RUN apt-get update \
    && apt-get install --no-install-recommends --yes \
        gstreamer1.0-tools gstreamer1.0-plugins-good gstreamer1.0-x \
    && rm -rf /var/lib/apt/lists/*

ENTRYPOINT ["gst-launch-1.0", "-v"]