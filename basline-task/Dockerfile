ARG OPENCODE_IMAGE=ghcr.io/anomalyco/opencode:1.18.18@sha256:f3e00f8e25500150373c817e24b13f2f08e2ccd4cafd53dc3ad4827d47863b6f
FROM ${OPENCODE_IMAGE}

WORKDIR /workspace

# OpenCode keeps transient session/cache data outside the bind-mounted workspace.
# /tmp is provided as a tmpfs by docker-compose.yml.
ENV HOME=/tmp/opencode-home \
    XDG_CONFIG_HOME=/tmp/opencode-config \
    XDG_DATA_HOME=/tmp/opencode-data \
    XDG_CACHE_HOME=/tmp/opencode-cache \
    OPENCODE_DISABLE_AUTOUPDATE=true

# Runtime required by the baseline repository. Frontend tests use Node's built-in
# test runner, while npm is available for the pinned React/Vite project.
RUN apk add --no-cache python3 py3-flask py3-pytest nodejs npm

# The upstream image defaults to root. A numeric unprivileged identity works
# without granting runtime privileges.
USER 65532:65532
