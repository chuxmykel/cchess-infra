#!/bin/sh
# Downloads two dashboards made by others from grafana.com into
# grafana/dashboards/community/ (git-ignored: they're theirs, not this
# repo's), where Grafana picks them up within a minute:
#
#   1860   Node Exporter Full - everything about the server, in detail
#   14114  PostgreSQL Exporter Quickstart - Postgres's cache, transactions,
#          locks, deadlocks and dead rows
#
#   scripts/fetch-community-dashboards.sh
#
# Run it from this folder (monitoring/), on the machine that runs the
# stack or before copying the folder there; again for their newest
# revisions. Both choose their data source in a dropdown, Prometheus.
set -eu

cd "$(dirname "$0")/.."
mkdir -p grafana/dashboards/community
for id in 1860 14114; do
  out=grafana/dashboards/community/$id.json
  curl -fsSL "https://grafana.com/api/dashboards/$id/revisions/latest/download" -o "$out.tmp"
  # A dashboard exported for sharing names its data source ${DS_...}, to be
  # filled in on import; provisioning doesn't, so it's this stack's here.
  sed -E 's/\$\{DS_[A-Z0-9_-]+\}/prometheus/g' "$out.tmp" > "$out"
  rm "$out.tmp"
  echo "fetched $out"
done
