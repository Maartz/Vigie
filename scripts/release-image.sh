#!/usr/bin/env bash
# Builds Vigie's image for amd64 and arm64 and pushes it to the GitHub registry, tagged
# with the version and latest. Run by hand, logged in with `docker login ghcr.io`:
#   scripts/release-image.sh 0.1.0
set -euo pipefail

version="${1:?Give the version, like 0.1.0}"
image="${VIGIE_IMAGE_REPO:-ghcr.io/maartz/vigie}"

cd "$(dirname "$0")/.."
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  --tag "$image:$version" \
  --tag "$image:latest" \
  --label "org.opencontainers.image.source=https://github.com/Maartz/Vigie" \
  --label "org.opencontainers.image.licenses=AGPL-3.0-or-later" \
  --label "org.opencontainers.image.version=$version" \
  --push .
echo "Pushed $image:$version and $image:latest"
