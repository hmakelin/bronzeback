FROM debian:trixie-slim AS packages

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install --no-install-recommends --yes \
        build-essential ca-certificates curl debhelper dpkg-dev

WORKDIR /src
COPY debian/bronzeback-core debian/bronzeback-core/

RUN cd debian/bronzeback-core \
    && dpkg-buildpackage -us -uc -b

RUN arch="$(dpkg --print-architecture)" \
    && case "$arch" in \
        amd64) geo_sha=a855355556bcc82bd488b99edb7d1a46e48523e2c02f3af7f28536dc97d6d04b; \
             mav_sha=3ddba9c7cbd15abe62afe0cb74ace7827844a5baae14be58660a98fe92d20453 ;; \
        arm64) geo_sha=f3e95a6173c58360e7e4f2c52b9dee9422c7cb9ae43c39c9b57f10dc7129d6bc; \
             mav_sha=f17c854604ec91b180fe1fd73b0a412015fcfa6e5d299c23017f9c9839dd2482 ;; \
        *) echo "Unsupported architecture: $arch" >&2; exit 1 ;; \
    esac \
    && mkdir -p /tmp/packages \
    && for plugin in geostream mavstream; do \
        case "$plugin" in geostream) version=1.0.0 ;; mavstream) version=1.1.1 ;; esac; \
        file="gstreamer1.0-${plugin}_${version}_${arch}.deb"; \
        curl --fail --location --silent --show-error \
            "https://github.com/hmakelin/${plugin}/releases/download/v${version}/${file}" \
            --output "/tmp/packages/${file}"; \
    done \
    && printf '%s  %s\n%s  %s\n' \
        "$geo_sha" "/tmp/packages/gstreamer1.0-geostream_1.0.0_${arch}.deb" \
        "$mav_sha" "/tmp/packages/gstreamer1.0-mavstream_1.1.1_${arch}.deb" \
        | sha256sum -c -

FROM debian:trixie-slim

ARG DEBIAN_FRONTEND=noninteractive
RUN printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d \
    && chmod 755 /usr/sbin/policy-rc.d
COPY --from=packages /tmp/packages/ /tmp/packages/
COPY --from=packages /src/debian/bronzeback-core_*_all.deb /tmp/packages/
RUN apt-get update \
    && apt-get install --no-install-recommends --yes /tmp/packages/*.deb \
    && rm -rf /tmp/packages /var/lib/apt/lists/*

ENTRYPOINT ["/usr/lib/bronzeback/bronzeback-core"]
