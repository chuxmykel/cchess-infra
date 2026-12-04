#!/bin/sh
# Makes .env (or the file named) from .env.example, giving every secret
# still blank a random value. Never replaces one already set.
#
#   scripts/gen-secrets.sh [file]
set -eu
cd "$(dirname "$0")/.."
target=${1:-.env}
[ -f "$target" ] || cp .env.example "$target"
chmod 600 "$target"

is_blank() {
  grep -q "^$1=$" "$target"
}

set_value() {
  updated=$(awk -v k="$1" -v v="$2" '$0 == k "=" { print k "=" v; next } { print }' "$target")
  printf '%s\n' "$updated" >"$target"
}

for key in DB_PASSWORD JWT_ACCESS_SECRET JWT_REFRESH_SECRET; do
  if is_blank "$key"; then
    set_value "$key" "$(openssl rand -hex 32)" # hex: never needs quoting
    echo "set $key"
  fi
done
