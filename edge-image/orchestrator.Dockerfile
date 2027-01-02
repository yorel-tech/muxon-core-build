# The orchestrator creates the edge VMs, so its image carries the edge image that goes with it.
# The build context is the output of build.sh.
ARG BASE=localhost:5000/yorel/orchestrator:latest
FROM ${BASE}
COPY muxon-edge.qcow2 VERSION /opt/muxon-edge-image/
