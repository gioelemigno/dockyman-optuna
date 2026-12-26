# Set in .env
ARG UV_VERSION
FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv

FROM ubuntu:24.04
# HTTPS certificates, needed by Python to download datasets
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=uv /uv /usr/local/bin/uv
ENV UV_LINK_MODE=copy
WORKDIR /app
# Python and dependencies first: this layer is rebuilt only when these files change.
# --locked: fail if uv.lock doesn't match pyproject.toml
COPY src/pyproject.toml src/uv.lock src/.python-version* ./
RUN --mount=type=cache,target=/root/.cache/uv uv sync --locked --no-dev --no-install-project
COPY src/ .
# Installs the project itself, if it is a package
RUN --mount=type=cache,target=/root/.cache/uv uv sync --locked --no-dev
