# syntax=docker/dockerfile:1
# The disk image of the VMs that Muxon creates as edge nodes. Build it with build.sh.
#
# The base is the official Alpine container image, pinned by its digest. apk checks the signature
# of every package with the keys of that image, and takes the security fixes of its branch.
FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS build

# For a proxy that ends TLS itself. The certificate stays in this stage.
RUN --mount=type=secret,id=ca \
    if [ -s /run/secrets/ca ]; then cat /run/secrets/ca >> /etc/ssl/certs/ca-certificates.crt; fi; \
    sed -i 's#://cdn\.alpinelinux\.org#://dl-cdn.alpinelinux.org#' /etc/apk/repositories; \
    apk add --no-cache openjdk25-jdk syslinux mtools dosfstools e2fsprogs sfdisk qemu-img

RUN apk add --no-cache --root /rootfs --initdb --keys-dir /etc/apk/keys \
      --repositories-file /etc/apk/repositories \
      alpine-baselayout busybox busybox-openrc busybox-mdev-openrc alpine-release openrc mkinitfs \
      linux-virt linux-firmware-none nftables iproute2 strongswan libcap-utils

# A Java runtime with only what the agent uses.
RUN jlink --add-modules java.base,java.compiler,java.desktop,java.instrument,java.logging,java.management,java.naming,java.prefs,java.scripting,java.sql,jdk.jfr,jdk.unsupported \
      --strip-java-debug-attributes --no-header-files --no-man-pages --compress zip-6 \
      --output /rootfs/opt/java

COPY --from=agent lib /rootfs/opt/muxon-edge-agent/lib
COPY --from=agent bin /rootfs/opt/muxon-edge-agent/bin
COPY rootfs/ /rootfs/
COPY configure.sh check.sh assemble.sh /build/

RUN chroot /rootfs /bin/sh < /build/configure.sh
RUN /build/check.sh /rootfs
RUN /build/assemble.sh /rootfs /out

FROM scratch
COPY --from=build /out/ /
