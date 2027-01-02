#!/bin/bash
# Builds the edge image and adds it to an orchestrator image that exists:
#   add-edge-image.sh <orchestrator image> -t <tag> [-t <tag>]...
# See edge-image/build.sh for the settings. The edge agent of muxon-core must be built.
set -euo pipefail

base=${1:?usage: add-edge-image.sh <orchestrator image> -t <tag> [-t <tag>]...}
shift
image=$(cd "$(dirname "$0")/../edge-image" && pwd)
output=${OUTPUT_DIR:-$image/out}

OUTPUT_DIR="$output" VERSION="${VERSION:-0.1.0}" "$image/build.sh"
DOCKER_BUILDKIT=1 docker build \
  --build-arg "BASE=$base" \
  "$@" \
  -f "$image/orchestrator.Dockerfile" \
  "$output"
