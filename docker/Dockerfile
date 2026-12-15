# Nebula local build image: same packages as the CI "Install build dependencies" step
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        bc build-essential bison flex zip p7zip-full \
        libc6 curl libstdc++6 git wget libssl-dev zstd \
        lld python3 patchutils ccache jq gawk ca-certificates cpio kmod \
    && rm -rf /var/lib/apt/lists/*
ENV HOME=/tmp
