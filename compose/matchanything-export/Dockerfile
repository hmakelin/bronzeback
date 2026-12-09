FROM debian:trixie-slim AS checkpoint-download

RUN apt-get update \
    && apt-get install --no-install-recommends --yes ca-certificates curl util-linux \
    && rm -rf /var/lib/apt/lists/*

COPY download-checkpoint.sh /app/download-checkpoint.sh
ENTRYPOINT ["sh", "/app/download-checkpoint.sh"]
CMD ["/input/model.ckpt"]

FROM debian:trixie-slim AS exporter

ENV PATH="/opt/venv/bin:${PATH}" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONPATH=/opt/matchanything

RUN apt-get update \
    && apt-get install --no-install-recommends --yes \
        ca-certificates libgomp1 python3 python3-venv \
    && python3 -m venv /opt/venv \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --only-binary=:all: torch==2.7.1 \
        --index-url https://download.pytorch.org/whl/cpu \
    && pip install --no-cache-dir --only-binary=:all: -r requirements.txt

COPY fetch-source.py .
RUN python fetch-source.py /opt/matchanything
COPY export.py test_export.py ./
RUN python -m unittest -v test_export

ENTRYPOINT ["python", "/app/export.py"]
CMD ["--checkpoint", "/input/model.ckpt", "--output", "/output/matchanything_eloftr.onnx"]
