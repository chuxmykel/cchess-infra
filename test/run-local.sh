#!/bin/sh
# The whole stack in Docker on this machine - the api built from
# $CCHESS_BE_DIR (../cchess-be), Caddy on https://localhost:8443 - with the
# smoke tests run against it, then taken down, volumes and all.
#
#   test/run-local.sh          up, test, down
#   KEEP=1 test/run-local.sh   left running afterwards
set -eu
cd "$(dirname "$0")/.."
export ENV_FILE=test/test.env
export COMPOSE_PROJECT_NAME=cchess-test

compose() {
  docker compose --env-file "$ENV_FILE" -f compose.yaml -f compose.local.yaml "$@"
}

take_down() {
  [ "${KEEP:-}" = 1 ] || compose down -v --remove-orphans >/dev/null 2>&1 || true
}
trap take_down EXIT
trap 'exit 130' INT TERM

# As a client trusts Let's Encrypt's on a real server.
trust_caddys_ca() {
  mkdir -p test/.state
  compose cp caddy:/data/caddy/pki/authorities/local/root.crt test/.state/caddy-root.crt >/dev/null
  export NODE_EXTRA_CA_CERTS=test/.state/caddy-root.crt
}

[ -d node_modules/socket.io-client ] || npm install --no-audit --no-fund
compose up -d --build --wait
trust_caddys_ca
node --test --test-timeout=120000 "test/*.test.mjs"
