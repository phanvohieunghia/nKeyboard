#!/usr/bin/env bash
# Build the Linux .deb packages inside Docker (works from macOS).
#   linux/build.sh              -> amd64 + arm64
#   ARCHES=amd64 linux/build.sh -> one architecture
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCHES="${ARCHES:-amd64 arm64}"
mkdir -p "$ROOT/linux/dist"

for arch in $ARCHES; do
    echo "==> building $arch"
    docker run --rm --platform "linux/$arch" -v "$ROOT":/src:ro -v "$ROOT/linux/dist":/out \
        ubuntu:24.04 bash -euo pipefail -c '
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -qq
            apt-get install -y -qq --no-install-recommends \
                cmake g++ make pkg-config libibus-1.0-dev libglib2.0-bin dpkg-dev file >/dev/null
            cmake -S /src/linux -B /tmp/build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr
            cmake --build /tmp/build -j"$(nproc)"
            (cd /tmp/build && ctest --output-on-failure)
            (cd /tmp/build && cpack -G DEB >/dev/null)
            cp /tmp/build/*.deb /out/
        '
done
ls -lh "$ROOT/linux/dist"
