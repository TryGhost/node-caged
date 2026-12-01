# syntax=docker/dockerfile:1@sha256:4edf897a3ffa55b89f906fc8cc78afdb3f1834cc9c7083565e611a8a7d5fe99e

# Node.js built with V8 pointer compression, packaged as a drop-in for the
# official node:<version>-trixie-slim image (same `node` user, entrypoint and
# CMD), with a pinned Corepack and without Yarn.
#
# Targets:
#   dist  - the built install tree (bin/, include/, lib/, share/), for tarballs
#   image - the runtime image (default)
#
# Compiling takes a couple of hours, so CI builds `dist` once and passes it to
# `image` with `--build-context dist=<dir>`, which takes the place of the stage
# below without building it again.

ARG NODE_VERSION=24.23.0
ARG COREPACK_VERSION=0.36.0
# Rust for Temporal, which Node 26+ builds in whenever a toolchain is present (as
# the official binaries do) and needs rustc >= 1.86 for; trixie packages 1.85.
# Older Node ignores it.
ARG RUST_VERSION=1.88.0

# ---- build -----------------------------------------------------------------
# Trixie, as the runtime below, so the binary links against the same glibc and
# libstdc++. Its gcc 14 meets Node 26's minimum (13.2).
FROM debian:trixie@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2 AS build
ARG NODE_VERSION
ARG RUST_VERSION

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates curl dirmngr gnupg ninja-build python3 xz-utils \
    && rm -rf /var/lib/apt/lists/*

ENV RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo PATH=/usr/local/cargo/bin:$PATH
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
        | sh -s -- -y --no-modify-path --profile minimal --default-toolchain "${RUST_VERSION}" \
    && rustc --version && cargo --version

# The release source tarball, verified the way the official images verify their
# binaries: SHASUMS256.txt signed by a Node.js releaser key (keys/node.keys,
# from nodejs/docker-node).
WORKDIR /build
COPY keys/node.keys /tmp/node.keys
RUN set -eux; \
    export GNUPGHOME="$(mktemp -d)"; \
    for key in $(cat /tmp/node.keys); do \
        { gpg --batch --keyserver hkps://keys.openpgp.org --recv-keys "$key" && gpg --batch --fingerprint "$key"; } || \
        { gpg --batch --keyserver keyserver.ubuntu.com --recv-keys "$key" && gpg --batch --fingerprint "$key"; }; \
    done; \
    curl -fsSLO "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}.tar.xz"; \
    curl -fsSLO "https://nodejs.org/dist/v${NODE_VERSION}/SHASUMS256.txt.asc"; \
    gpg --batch --decrypt --output SHASUMS256.txt SHASUMS256.txt.asc; \
    gpgconf --kill all; \
    rm -rf "$GNUPGHOME"; \
    grep " node-v${NODE_VERSION}.tar.xz\$" SHASUMS256.txt | sha256sum -c -; \
    tar -xJf "node-v${NODE_VERSION}.tar.xz" --strip-components=1; \
    rm "node-v${NODE_VERSION}.tar.xz" SHASUMS256.txt SHASUMS256.txt.asc

# --ninja: make hands the build to Ninja (passing -j on), whose [done/total]
# step counter shows how far along the build is in the log. Same compiler
# flags as the Make build.
RUN ./configure --ninja --prefix=/usr/local --experimental-enable-pointer-compression \
    && make -j"$(nproc)" \
    && make install DESTDIR=/out \
    && [ "$(/out/usr/local/bin/node -p 'process.config.variables.v8_enable_pointer_compression')" = 1 ]

# ---- dist ------------------------------------------------------------------
FROM scratch AS dist
COPY --from=build /out/usr/local/ /

# ---- image -----------------------------------------------------------------
FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS image
ARG NODE_VERSION
ARG COREPACK_VERSION

RUN groupadd --gid 1000 node \
    && useradd --uid 1000 --gid node --shell /bin/bash --create-home node

ENV NODE_VERSION=${NODE_VERSION}

COPY --from=dist / /usr/local/

# Corepack at a pinned version on every Node: 24 bundles one, 25+ doesn't. No
# Yarn - the official images add Yarn 1 here; package managers come from
# Corepack instead.
RUN set -eux; \
    ln -s /usr/local/bin/node /usr/local/bin/nodejs; \
    npm install -g "corepack@${COREPACK_VERSION}"; \
    npm cache clean --force; \
    rm -rf /tmp/* /root/.npm; \
    # smoke tests (`! cmd` never trips set -e, hence the ifs)
    if ldd /usr/local/bin/node | grep 'not found'; then exit 1; fi; \
    [ "$(node --version)" = "v${NODE_VERSION}" ]; \
    [ "$(node -p 'process.config.variables.v8_enable_pointer_compression')" = 1 ]; \
    npm --version; \
    [ "$(corepack --version)" = "${COREPACK_VERSION}" ]; \
    if command -v yarn || command -v yarnpkg; then exit 1; fi

COPY docker-entrypoint.sh /usr/local/bin/
ENTRYPOINT ["docker-entrypoint.sh"]

CMD ["node"]
