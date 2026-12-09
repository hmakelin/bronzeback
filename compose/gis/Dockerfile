FROM debian:trixie-slim AS packages

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install --no-install-recommends --yes build-essential dpkg-dev

WORKDIR /src
COPY debian/bronzeback-gis debian/bronzeback-gis/

RUN apt-get build-dep --no-install-recommends --yes ./debian/bronzeback-gis \
    && cd debian/bronzeback-gis \
    && dpkg-buildpackage -us -uc -b

FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive
RUN printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d \
    && chmod 755 /usr/sbin/policy-rc.d
COPY --from=packages /src/debian/bronzeback-gis_*_all.deb /tmp/packages/
RUN apt-get update \
    && apt-get install --no-install-recommends --yes /tmp/packages/*.deb \
    && rm -rf /tmp/packages /var/lib/apt/lists/*

COPY compose/gis/entrypoint /usr/local/bin/bronzeback-container
RUN chmod 755 /usr/local/bin/bronzeback-container

ENTRYPOINT ["/usr/local/bin/bronzeback-container"]
