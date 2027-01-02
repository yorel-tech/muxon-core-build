#!/bin/bash
# Builds muxon-edge.qcow2 and VERSION from the edge agent of muxon-core.
#
#   MUXON_CORE_DIR  muxon-core with a built agent (./gradlew :services:muxon-edge-agent:installDist)
#   OUTPUT_DIR      where the two files go, default ./out
#   VERSION         release of Muxon, default 0.1.0
#   CA_BUNDLE       optional certificates for a proxy that ends TLS; not part of the image
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
core=${MUXON_CORE_DIR:-$here/../../muxon-core}
agent=$core/services/muxon-edge-agent/build/install/muxon-edge-agent
output=${OUTPUT_DIR:-$here/out}
version=${VERSION:-0.1.0}

if [ ! -d "$agent/lib" ]; then
  echo "ERROR: the edge agent is not built. Run: (cd $core && ./gradlew :services:muxon-edge-agent:installDist)" >&2
  exit 1
fi

args=(--build-context "agent=$agent" --output "type=local,dest=$output")
for name in http_proxy https_proxy no_proxy; do
  if [ -n "${!name:-}" ]; then args+=(--build-arg "$name=${!name}" --network host); fi
done
if [ -n "${CA_BUNDLE:-}" ]; then args+=(--secret "id=ca,src=$CA_BUNDLE"); fi

DOCKER_BUILDKIT=1 docker build "${args[@]}" "$here"
echo "$version-$(sha256sum "$output/muxon-edge.qcow2" | cut -c1-8)" > "$output/VERSION"
echo "Edge image $(cat "$output/VERSION"), $(du -h "$output/muxon-edge.qcow2" | cut -f1)"
