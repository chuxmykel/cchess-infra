#!/bin/sh
# Whether the api is up and its certificate has MIN_CERT_DAYS (14) left -
# for a cron job or an uptime service. Exits 1 if not.
#
#   scripts/check.sh <domain>
set -eu
domain=${1:?usage: check.sh <domain>}
min_days=${MIN_CERT_DAYS:-14}

# The status on the first line, the certificate chain after it.
response=$(curl -s -o /dev/null --max-time 10 -w '%{http_code}\n%{certs}' "https://$domain/health" || true)
status=$(echo "$response" | head -n 1)
expires=$(echo "$response" | sed 1d | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)

epoch_of() {
  date -d "$1" +%s 2>/dev/null || date -j -f '%b %e %T %Y %Z' "$1" +%s
}

if [ -z "$expires" ]; then
  echo "$domain: no certificate read (health ${status:-000})"
  exit 1
fi
days=$((($(epoch_of "$expires") - $(date +%s)) / 86400))
echo "$domain: health $status, certificate good for $days more days"
[ "$status" = 200 ] && [ "$days" -ge "$min_days" ]
