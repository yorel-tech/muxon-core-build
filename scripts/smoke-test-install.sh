#!/usr/bin/env bash
# Install Muxon Core from the packaged Compose kit with locally built images, then check that a
# user could sign in, that the worker and console proxy are up, and that a plugin can be switched on.
# Leaves nothing behind.
#
# Usage: VERSION=1.2.3 REGISTRY=ghcr.io/yorel-tech ./scripts/smoke-test-install.sh
#
# Env:
#   VERSION, REGISTRY, REGISTRY_NAMESPACE   same values as build-images.sh
#   SMOKE_HTTPS_PORT                        host port for the test install (default 8443)
#   KEYCLOAK_IMAGE                          other source for the bundled Keycloak image
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
BUILD_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
CORE_DIR="${MUXON_CORE_DIR:-$BUILD_ROOT/../muxon-core}"
REGISTRY=${REGISTRY:-localhost:5000}
: "${REGISTRY_NAMESPACE:=yorel}"
VERSION=${VERSION:-$(tr -d '[:space:]' <"$BUILD_ROOT/VERSION")}
PORT=${SMOKE_HTTPS_PORT:-8443}
URL="https://localhost:${PORT}"
REALM="$URL/realms/muxon-dev"

if [[ -n "$(docker ps -aq --filter label=com.docker.compose.project=muxon)" ]] ||
  [[ -n "$(docker volume ls -q --filter label=com.docker.compose.project=muxon)" ]]; then
  echo "ERROR: a Muxon Compose install already exists on this host; not touching it." >&2
  exit 1
fi

export VERSION
"$SCRIPT_DIR/package-compose-install.sh"

WORK=$(mktemp -d)
compose() {
  local files=(-f "$WORK/kit/compose/muxon.yml")
  [[ ! -f "$WORK/kit/compose/plugins.yml" ]] || files+=(-f "$WORK/kit/compose/plugins.yml")
  docker compose "${files[@]}" "$@"
}
cleanup() {
  local status=$?
  if [[ -f "$WORK/kit/compose/.env" ]]; then
    if [[ "$status" -ne 0 ]]; then
      compose ps -a || true
      compose logs --no-color --tail 80 || true
    fi
    compose down -v --remove-orphans >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

mkdir "$WORK/kit"
tar -xzf "$BUILD_ROOT/dist/compose-install/muxon-compose-install-${VERSION}.tar.gz" \
  -C "$WORK/kit" --strip-components 1

export MUXON_IMAGE_PREFIX="${REGISTRY}/${REGISTRY_NAMESPACE}"
(cd "$WORK/kit" && ./install.sh --non-interactive --public-host localhost --https-port "$PORT" \
  --admin-user admin@example.com)

request() { curl -sk --noproxy '*' "$@"; }
fail() {
  echo "ERROR: $*" >&2
  exit 1
}

echo "==> Web console"
request -f "$URL/" | grep -qi '<html' || fail "the console did not serve a page"
request -f "$URL/api/oidc-config" | grep -qF "\"authority\":\"$REALM\"" ||
  fail "the console points browsers at the wrong sign-in address"

echo "==> Sign-in"
request -f "$REALM/.well-known/openid-configuration" | grep -qF "\"issuer\":\"$REALM\"" ||
  fail "Keycloak reports the wrong issuer"
login_page=$(request -L "$REALM/protocol/openid-connect/auth?client_id=muxon-web&response_type=code&scope=openid&redirect_uri=$URL/auth/callback")
grep -q 'id="kc-form-login"' <<<"$login_page" || fail "Keycloak did not show the sign-in form"

echo "==> API"
code=$(request -o /dev/null -w '%{http_code}' "$URL/api/v1/tenants")
[[ "$code" == "401" ]] || fail "expected 401 from the API without a token, got $code"

# The API must accept tokens from the bundled Keycloak. This one belongs to a service account that
# is not a Muxon user, so it proves that the signature and issuer were accepted, not a user's role.
token=$(request -f -d grant_type=client_credentials -d client_id=muxon-api \
  --data-urlencode "client_secret@$WORK/kit/secrets/muxon-oidc-secret" \
  "$REALM/protocol/openid-connect/token" | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p')
[[ -n "$token" ]] || fail "Keycloak did not issue a token"
request -o /dev/null -D "$WORK/headers" -H "Authorization: Bearer $token" "$URL/api/v1/tenants"
if grep -qi 'invalid_token' "$WORK/headers"; then
  cat "$WORK/headers" >&2
  fail "the API rejected a token from the bundled Keycloak"
fi

echo "==> VM console proxy"
code=$(request --http1.1 -o /dev/null -w '%{http_code}' --max-time 5 \
  -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
  -H 'Sec-WebSocket-Key: c21va2UtdGVzdC1rZXkhIQ==' -H "Origin: $URL" \
  "$URL/ws/console?token=none" || true)
[[ "$code" == "101" ]] || fail "expected the console proxy to accept a WebSocket, got $code"

echo "==> Plugin"
# The sample plugin of muxon-core, which is not part of the kit.
SAMPLE="$CORE_DIR/samples/sample-plugin"
[[ -d "$SAMPLE/build/install" ]] || fail "missing the sample plugin. Run first: make build-oss"
docker build -q -t "$MUXON_IMAGE_PREFIX/plugin-sample:$VERSION" "$SAMPLE" >/dev/null
install -D -m 0644 "$SAMPLE/src/main/resources/plugin.yaml" "$WORK/kit/plugins/sample/plugin.yaml"
(cd "$WORK/kit" && ./muxon.sh plugin enable sample --with email-sender --yes)

in_database() { compose exec -T postgres psql -U muxon -d "$1" -v ON_ERROR_STOP=1 -tAc "$2" </dev/null; }
plugin_works() { (cd "$WORK/kit" && ./muxon.sh plugin list) | grep -q '^sample .*works'; }
wait_for_plugin() {
  local deadline=$((SECONDS + 180))
  until plugin_works; do
    [[ "$SECONDS" -lt "$deadline" ]] || fail "the plugin does not work $1"
    sleep 5
  done
}
wait_for_plugin "after it was switched on"
in_database muxon_plugin_sample "INSERT INTO items (id, tenant_id, text) VALUES ('1', 'none', 'kept')" >/dev/null
# Core asks the plugin for the code of its pages and delivers it itself.
code_hash=$(in_database muxon "SELECT code_hash FROM plugin_ui_modules WHERE code_hash IS NOT NULL LIMIT 1")
request -f "$URL/api/v1/ui/modules/$code_hash.js" | grep -q 'export' || fail "the code of a page is missing"
code=$(request -o /dev/null -w '%{http_code}' "$URL/api/v1/plugins/sample/overview")
[[ "$code" == "401" ]] || fail "expected 401 from the API of the plugin without a token, got $code"

echo "==> Reinstalling over the same data"
# New containers and no generated config, as after an upgrade.
compose down >/dev/null 2>&1
docker volume rm muxon_service_config >/dev/null
compose up -d >/dev/null 2>&1
deadline=$((SECONDS + 300))
until request -f "$URL/api/v1/status" >/dev/null && request -f "$REALM" >/dev/null; do
  [[ "$SECONDS" -lt "$deadline" ]] || fail "the install did not come back on its existing data"
  sleep 3
done

echo "==> Backup, restore and upgrade"
# A signing key that survives the round trip shows that Keycloak's database came back.
realm_key() { request -f "$REALM" | sed -n 's/.*"public_key":"\([^"]*\)".*/\1/p'; }
key_before=$(realm_key)
[[ -n "$key_before" ]] || fail "Keycloak did not report its signing key"
(cd "$WORK/kit" && ./muxon.sh backup -o "$WORK/backup.tar.gz")
# Lose the database, as after a disk failure, then restore over what is left.
compose down >/dev/null 2>&1
docker volume rm muxon_postgres_data >/dev/null
(cd "$WORK/kit" && ./muxon.sh restore "$WORK/backup.tar.gz" --yes --no-safety-backup)
[[ "$(realm_key)" == "$key_before" ]] || fail "the restore did not bring Keycloak's data back"
wait_for_plugin "after the restore"
[[ "$(in_database muxon_plugin_sample "SELECT text FROM items")" == "kept" ]] ||
  fail "the restore did not bring the data of the plugin back"
(cd "$WORK/kit" && ./muxon.sh upgrade --version "$VERSION")
wait_for_plugin "after the upgrade"
(cd "$WORK/kit" && ./muxon.sh plugin disable sample)
! plugin_works || fail "the plugin is still on"

echo "Install smoke test passed for $VERSION"
