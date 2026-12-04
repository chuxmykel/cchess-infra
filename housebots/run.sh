#!/bin/sh
# One opponent per HOUSE_BOTS entry, username:time:mode[:level], each
# started again a few seconds after it exits (README, "House bots").
set -eu
: "${HOUSE_BOTS:?set HOUSE_BOTS in .env}"
: "${HOUSE_BOT_PASSWORD:?set HOUSE_BOT_PASSWORD in .env}"
export BOT_PASSWORD="$HOUSE_BOT_PASSWORD"
export EXPO_PUBLIC_SERVER_URL="${HOUSE_BOT_SERVER:-http://api:3000}"
default_level="${HOUSE_BOT_LEVEL:-medium}"

die() {
  echo "HOUSE_BOTS: $*" >&2
  exit 1
}

entries() {
  echo "$HOUSE_BOTS" | tr ',' ' '
}

# Sets user, time, mode and level from one entry.
read_entry() {
  IFS=: read -r user time mode level <<EOF
$1
EOF
  mode=${mode:-rated}
  level=${level:-$default_level}
}

check_entry() {
  [ -n "$time" ] || die "$user has no time control"
  case $mode in
    rated | casual) ;;
    *) die "$user's mode is \"$mode\" - rated or casual" ;;
  esac
  case $level in
    easy | medium | hard) ;;
    *) die "$user's level is \"$level\" - easy, medium or hard" ;;
  esac
}

play_forever() {
  casual=
  if [ "$mode" = casual ]; then casual=--casual; fi
  while true; do
    # shellcheck disable=SC2086 # $casual vanishes when empty
    node opponent.js --user "$user" --time "$time" $casual \
      --level "$level" --delay 800 --games 1000000 || true
    sleep 5
  done
}

for entry in $(entries); do
  read_entry "$entry"
  check_entry
done

# Started from this shell, not a pipe's subshell, so `wait` waits for them.
for entry in $(entries); do
  read_entry "$entry"
  play_forever &
done
trap 'exit 0' INT TERM
wait
