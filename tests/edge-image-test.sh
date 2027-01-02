#!/usr/bin/env bash
# Tests the check of the edge image and the script that adds it to an image, with stand-ins.
#   ./tests/edge-image-test.sh
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
failed=0
count=0

check() {
  # check WHAT COMMAND...
  local what="$1"
  shift
  count=$((count + 1))
  if "$@"; then
    echo "ok   $what"
  else
    echo "FAIL $what"
    sed 's/^/     /' "$T/output" 2>/dev/null
    failed=$((failed + 1))
  fi
}

# A root file system that passes the check.
good_root() {
  local root="$T/root$count"
  mkdir -p "$root/etc" "$root/opt" "$root/var" "$root/root" "$root/usr/sbin" "$root/bin" "$root/sbin"
  echo 'root:!::0:::::' >"$root/etc/shadow"
  echo '::sysinit:/sbin/openrc sysinit' >"$root/etc/inittab"
  echo "$root"
}

image_check() { sh "$ROOT/edge-image/check.sh" "$1" >"$T/output" 2>&1; }
refused() { ! image_check "$1" && grep -q "$2" "$T/output"; }

root=$(good_root)
check "a clean image passes" image_check "$root"

root=$(good_root)
printf -- '-----BEGIN EC PRIVATE KEY-----\n' >"$root/etc/server.pem"
check "a private key is refused" refused "$root" "private key"

root=$(good_root)
touch "$root/usr/sbin/sshd"
check "an SSH server is refused" refused "$root" "contains sshd"

root=$(good_root)
echo 'root::0:::::' >"$root/etc/shadow"
check "a root account that can sign in is refused" refused "$root" "root can sign in"

root=$(good_root)
echo 'tty1::respawn:/sbin/getty 38400 tty1' >>"$root/etc/inittab"
check "a sign-in on a terminal is refused" refused "$root" "asks for a sign-in"

# add-edge-image.sh, with a docker that writes the image file and records how it was called.
mkdir -p "$T/path" "$T/core/services/muxon-edge-agent/build/install/muxon-edge-agent/lib"
cat >"$T/path/docker" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$CALLS"
[ -z "${FAIL_DOCKER:-}" ] || exit 1
for argument in "$@"; do
  case "$argument" in
    type=local,dest=*) mkdir -p "${argument#*dest=}" && echo image >"${argument#*dest=}/muxon-edge.qcow2" ;;
  esac
done
FAKE
chmod +x "$T/path/docker"

add() {
  : >"$T/calls"
  env PATH="$T/path:$PATH" CALLS="$T/calls" MUXON_CORE_DIR="$T/core" OUTPUT_DIR="$T/out" VERSION=1.2.3 \
    CA_BUNDLE= http_proxy= https_proxy= no_proxy= "$@" >"$T/output" 2>&1
}
script="$ROOT/scripts/add-edge-image.sh"

check "adds the image under every tag" add "$script" repo/orchestrator:1.2.3 -t repo/orchestrator:1.2.3 -t repo/orchestrator:latest
check "builds on the orchestrator image" grep -q -- "BASE=repo/orchestrator:1.2.3 -t repo/orchestrator:1.2.3 -t repo/orchestrator:latest" "$T/calls"
check "writes the release and the image hash as the version" grep -Eq '^1\.2\.3-[0-9a-f]{8}$' "$T/out/VERSION"

: >"$T/calls"
fails_with_docker() {
  ! env FAIL_DOCKER=1 PATH="$T/path:$PATH" CALLS="$T/calls" MUXON_CORE_DIR="$T/core" OUTPUT_DIR="$T/out2" \
    "$script" repo/orchestrator:1 -t x >"$T/output" 2>&1
}
check "stops when the image does not build" fails_with_docker
not_tagged() { ! grep -q orchestrator.Dockerfile "$T/calls"; }
check "does not tag an image then" not_tagged

missing() {
  ! env PATH="$T/path:$PATH" CALLS="$T/calls" MUXON_CORE_DIR="$T/nothing" "$script" repo/orchestrator:1 -t x >"$T/output" 2>&1 &&
    grep -q installDist "$T/output"
}
check "says how to build the agent when it is missing" missing

echo "$((count - failed))/$count passed"
[ "$failed" -eq 0 ]
