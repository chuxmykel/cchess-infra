#!/bin/sh
# Checks that need no running stack, each in a container so nothing has to
# be installed here: the compose files parse, the shell scripts are lint
# clean, and cloud-init accepts the provisioning file.
set -eu

cd "$(dirname "$0")/.."

echo "== compose config"
# .env.example's secrets are blank, which compose.yaml refuses: fill a copy
# in, as a real server's .env is.
mkdir -p test/.state
rm -f test/.state/example.env
scripts/gen-secrets.sh test/.state/example.env >/dev/null
ENV_FILE=test/.state/example.env docker compose --env-file test/.state/example.env -f compose.yaml config -q
ENV_FILE=test/test.env docker compose --env-file test/test.env -f compose.yaml -f compose.local.yaml config -q
ENV_FILE=test/e2e.env docker compose --env-file test/e2e.env -f compose.yaml -f compose.local.yaml -f compose.e2e.yaml config -q
# The home monitoring stack: its .env and tunnel config are each machine's
# own, so the examples stand in.
cp monitoring/.env.example test/.state/monitoring.env
sed -i.bak 's/^GRAFANA_ADMIN_PASSWORD=$/GRAFANA_ADMIN_PASSWORD=x/' test/.state/monitoring.env
docker compose --env-file test/.state/monitoring.env -f monitoring/compose.yaml config -q

echo "== only caddy publishes ports"
# Docker's firewall rules come before ufw's, so a published port is open to
# the internet whatever ufw says (unless daemon.json keeps it local): refuse
# one anywhere but Caddy before it reaches a server. Caddy's are checked to
# be seen, so "none" elsewhere can't mean "not read".
ENV_FILE=test/.state/example.env docker compose --env-file test/.state/example.env -f compose.yaml --profile cluster --profile monitoring config --format json |
  python3 -I -c '
import json, sys
services = json.load(sys.stdin)["services"]
published = {name: s.get("ports", []) for name, s in services.items()}
assert published.get("caddy"), "caddy publishes no ports - is this the right file?"
others = {name: ports for name, ports in published.items() if ports and name != "caddy"}
if others:
    sys.exit(f"only caddy may publish ports, but: {others}")
print("ok: " + ", ".join(sorted(published)))
'

echo "== shellcheck"
docker run --rm -v "$PWD:/mnt:ro" -w /mnt koalaman/shellcheck:v0.10.0 \
  backup/backup.sh backup/restore.sh backup/restore-drill.sh scripts/gen-secrets.sh scripts/deploy.sh scripts/maintenance.sh scripts/secrets.sh \
  test/run-local.sh test/run-remote.sh test/static-checks.sh test/e2e-stack.sh \
  monitoring/scripts/fetch-community-dashboards.sh

echo "== monitoring configs"
# Each checked by its own program, in the version compose.yaml runs.
docker run --rm -v "$PWD/alloy:/a:ro" grafana/alloy:v1.22.0 fmt /a/config.alloy >/dev/null
docker run --rm --entrypoint promtool -v "$PWD/monitoring/prometheus:/p:ro" prom/prometheus:v3.16.0 check config /p/prometheus.yml
docker run --rm -v "$PWD/monitoring/loki:/l:ro" grafana/loki:3.7.11 -config.file=/l/loki.yaml -verify-config
docker run --rm -v "$PWD/monitoring/tempo:/t:ro" grafana/tempo:3.1.1 -config.file=/t/tempo.yaml -config.verify=true
python3 -I -c 'import json, sys; [json.load(open(f)) for f in sys.argv[1:]]' monitoring/grafana/dashboards/*.json

echo "== cloud-init schema"
docker run --rm -v "$PWD/provision:/p:ro" ubuntu:24.04 sh -c \
  'apt-get update -qq >/dev/null && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq cloud-init >/dev/null 2>&1 && cloud-init schema --config-file /p/cloud-init.yaml --annotate'

echo "all static checks passed"
