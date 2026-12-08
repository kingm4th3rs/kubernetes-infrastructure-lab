FROM postgres:18.7-bookworm

ARG PATRONI_VERSION=4.1.5

USER root

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        python3 \
        python3-venv \
    && python3 -m venv /opt/patroni \
    && /opt/patroni/bin/pip install --no-cache-dir \
        "patroni[psycopg3]==${PATRONI_VERSION}" \
        "kubernetes" \
    && /opt/patroni/bin/pip check \
    && apt-get purge -y --auto-remove python3-venv \
    && rm -rf /var/lib/apt/lists/*

ENV PATH="/opt/patroni/bin:${PATH}"
ENV PGDATA="/var/lib/postgresql/18/docker"

USER postgres

ENTRYPOINT ["patroni"]
