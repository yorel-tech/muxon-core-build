# muxon-core-build

OSS Docker image and Helm packaging helpers for Muxon Core and shared web assets.

Enterprise/appliance packaging lives in [`muxon-enterprise-build`](../muxon-enterprise-build).

## Layout

Clone as siblings under one parent (for example `development/`):

```text
development/
  muxon-core/
  muxon-core-build/   ← you are here
  muxon-web/
```

Override paths with `MUXON_CORE_DIR` / `MUXON_WEB_DIR` if needed.

## Prerequisites

- Docker with BuildKit (`DOCKER_BUILDKIT=1` is default on modern Docker)
- Your user in the `docker` group:

  ```bash
  sudo usermod -aG docker "$USER"
  # then log out/in, or: newgrp docker
  ```

- Java 25 + the Gradle wrapper in `muxon-core` (used to pre-build JARs for `core-services`)

Optional: `sudo ./scripts/install-prerequisites.sh --minimal`

## Build OSS Docker images

```bash
cd muxon-core-build
make images-oss
```

This:

1. Builds service JARs in `../muxon-core` (`core-services`, `muxon-initializer`, `orchestrator`, `console-proxy`) and the edge agent
2. Builds images from those JARs plus `web` from `../muxon-web`
3. Builds the [edge image](#edge-image) and adds it to the `orchestrator` image

Push to a local registry (default `localhost:5000/yorel/...`):

```bash
make registry-up
make images-oss-push
```

Publish to GHCR:

```bash
make publish-ghcr-oss
```

## Edge image

`edge-image/` builds the disk of the VMs that Muxon creates for edge nodes: Alpine Linux 3.25.1 with the edge agent, `nft`, `ip` and strongSwan. It is about 140 MB. The image has no SSH server, no key and no way to sign in; the VM gets its settings and certificate from a disk that Muxon attaches for the first start.

The base is the official `alpine:3.25.1` container image, pinned by digest, and `apk` checks the signature of every package. `orchestrator` images carry the result in `/opt/muxon-edge-image`, with a `VERSION` file.

To build it alone:

```bash
(cd ../muxon-core && ./gradlew :services:muxon-edge-agent:installDist)
./edge-image/build.sh   # edge-image/out/muxon-edge.qcow2 and VERSION
```

Behind a proxy, set `http_proxy` and `https_proxy`, and `CA_BUNDLE` when the proxy ends TLS. To start the image in QEMU and drive it as Muxon does, run in `muxon-core` (needs `qemu-system-x86_64`, `qemu-img` and `xorriso`):

```bash
MUXON_EDGE_IMAGE=$PWD/../muxon-core-build/edge-image/out/muxon-edge.qcow2 \
  ./gradlew :integration-tests:test --tests '*EdgeImageBootTest'
```

`make check` tests the scripts.

## Compose install kit

Package the operator kit (Compose file, templates, `install.sh`, `muxon.sh`, `INSTALL.md`) for a versioned OSS release:

```bash
VERSION=1.2.3 ./scripts/package-compose-install.sh
# dist/compose-install/muxon-compose-install-1.2.3.tar.gz
# dist/compose-install/muxon-compose-install-1.2.3.zip
```

Before you publish, install from that kit with the images you just built and check sign-in, the API, the console proxy and a backup, restore and upgrade (needs a host without an existing Muxon Compose install):

```bash
VERSION=1.2.3 ./scripts/smoke-test-install.sh
```

Both workflows run this test before they push images.

`.github/workflows/oss-release.yml` builds that archive and attaches it to the GitHub Release next to the Helm chart. The weekly `build-images` workflow does not publish the kit.

## Useful variables

| Variable | Default | Meaning |
|---|---|---|
| `VERSION` | contents of `VERSION` | Image tag |
| `REGISTRY` | `localhost:5000` | Registry host |
| `REGISTRY_NAMESPACE` | `yorel` | Path under registry |
| `EXTRA_TAGS` | `latest` | Further image tags, space separated |

## Releasing

1. Run the **OSS Release** workflow by hand with the version and `publish` off. It packages the kit and the chart without publishing anything.
2. Push a tag such as `v1.2.3` to this repository, or run the workflow again with `publish` on. It builds the images from the default branches of `muxon-core` and `muxon-web`, tests the install, pushes the images as `1.2.3` and `latest`, and creates the GitHub Release.
3. First release only: make the five image packages public in the organization's package settings, or nobody outside it can pull them.

`build-images.yml` publishes `main` images every Monday. It never moves `latest`.
