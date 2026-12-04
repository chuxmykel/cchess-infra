#!/bin/sh
# The smoke tests against a deployed server. Only the read-only ones,
# unless ALLOW_DESTRUCTIVE=1: then the api is restarted and a backup
# restored over the database - a test server only.
#
#   [ALLOW_DESTRUCTIVE=1] test/run-remote.sh <ssh host> <https base URL>
set -eu
cd "$(dirname "$0")/.."
# shellcheck source=../scripts/lib.sh
. scripts/lib.sh

usage="usage: run-remote.sh <ssh host> <https base URL>"
export REMOTE_HOST="${1:?$usage}"
export BASE_URL="${2:?$usage}"
export REMOTE_DIR="$remote_dir"
HTTP_URL="http://$(node -e 'console.log(new URL(process.argv[1]).host)' "$BASE_URL")"
export HTTP_URL

# A server on Caddy's own CA (CADDY_TLS=internal) is trusted as run-local.sh trusts its own.
trust_servers_ca_if_internal() {
  in_stack "$REMOTE_HOST" "grep -qx 'CADDY_TLS=internal' .env" || return 0
  mkdir -p test/.state
  ca="test/.state/$REMOTE_HOST-caddy-root.crt"
  in_stack "$REMOTE_HOST" "docker compose cp caddy:/data/caddy/pki/authorities/local/root.crt -" 2>/dev/null |
    tar -xO >"$ca"
  export NODE_EXTRA_CA_CERTS="$ca"
}

[ -d node_modules/socket.io-client ] || npm install --no-audit --no-fund
trust_servers_ca_if_internal
node --test --test-timeout=180000 "test/*.test.mjs"
