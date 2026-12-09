FROM debian:trixie-slim

RUN apt-get update \
	&& apt-get install --no-install-recommends --yes ca-certificates python3-venv \
	&& rm -rf /var/lib/apt/lists/*

RUN python3 -m venv /opt/gdown \
	&& /opt/gdown/bin/pip install --no-cache-dir gdown==6.5.2
ENV PATH="/opt/gdown/bin:${PATH}"

COPY download-maps /usr/local/bin/download-maps
ENTRYPOINT ["bash", "/usr/local/bin/download-maps"]