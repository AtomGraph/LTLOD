# The unattended refresh's toolbox (make/refresh-on-server.sh): everything the ETL calls, so the
# server needs only Docker. The checkout is mounted at its own host path and the host's Docker socket
# is passed in, so etl/lib/csv2rdf.sh's `docker run -v <checkout path>/…` resolves on the host.
FROM eclipse-temurin:21-jdk-noble

ARG JENA_VERSION=5.6.0
ARG DOCKER_CLI_VERSION=27.3.1

# gawk: refresh.sh/data-lib.sh take length() of an array; perl: shasum; gh: the data release;
# jq: etl/elections/fetch-arcgis.sh
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends \
        make gawk perl xmlstarlet xsltproc zstd curl ca-certificates git openssl gh jq \
 && rm -rf /var/lib/apt/lists/*

# Jena 5.6.0 - arq 6.x cannot write quad CONSTRUCT results (apache/jena#4091)
RUN curl -fsSL "https://archive.apache.org/dist/jena/binaries/apache-jena-${JENA_VERSION}.tar.gz" -o /tmp/jena.tgz \
 && echo "$(curl -fsSL "https://archive.apache.org/dist/jena/binaries/apache-jena-${JENA_VERSION}.tar.gz.sha512" | awk '{print $1}')  /tmp/jena.tgz" | sha512sum -c - \
 && mkdir -p /opt/jena && tar -xzf /tmp/jena.tgz -C /opt/jena --strip-components=1 && rm /tmp/jena.tgz

# the Docker CLI only (the daemon is the host's, through the mounted socket) - for CSV2RDF
RUN arch="$(uname -m)" \
 && curl -fsSL "https://download.docker.com/linux/static/stable/${arch}/docker-${DOCKER_CLI_VERSION}.tgz" \
    | tar -xzf - -C /usr/local/bin --strip-components=1 docker/docker

COPY --from=ghcr.io/astral-sh/uv:0.9.7 /uv /uvx /usr/local/bin/

ENV JENA_HOME=/opt/jena \
    PATH=/opt/jena/bin:$PATH \
    UV_CACHE_DIR=/cache/uv \
    UV_PYTHON_INSTALL_DIR=/cache/python
# the checkout is owned by the host user; the container runs as root
RUN git config --system --add safe.directory '*'
