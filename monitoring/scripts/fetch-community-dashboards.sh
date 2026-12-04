#!/bin/sh
# Downloads two community dashboards from grafana.com into
# grafana/dashboards/community/ (git-ignored), for Grafana to pick up:
# 1860, Node Exporter Full, and 14114, PostgreSQL Exporter Quickstart.
# Again for their newest revisions.
#
#   monitoring/scripts/fetch-community-dashboards.sh
set -eu
cd "$(dirname "$0")/.."
dir=grafana/dashboards/community
mkdir -p "$dir"

# A dashboard shared for import names its data source ${DS_...}, which
# provisioning never fills in: it becomes this stack's Prometheus.
use_our_prometheus() {
  sed -E 's/\$\{DS_[A-Z0-9_-]+\}/prometheus/g'
}

for id in 1860 14114; do
  curl -fsSL "https://grafana.com/api/dashboards/$id/revisions/latest/download" -o "$dir/$id.download"
  use_our_prometheus <"$dir/$id.download" >"$dir/$id.json"
  rm "$dir/$id.download"
  echo "fetched $dir/$id.json"
done
