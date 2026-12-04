#!/bin/sh
# Maintenance on a server, timed for when no live game is on (README,
# "Waiting for the games").
#
#   scripts/maintenance.sh <ssh host> status           on or not, when it begins, live games left
#   scripts/maintenance.sh <ssh host> start [minutes]  announce it ($NOTICE_MINUTES, 5)
#   scripts/maintenance.sh <ssh host> drain [minutes]  announce it, then wait for it to begin
#                                                      and the live games to finish
#   scripts/maintenance.sh <ssh host> end              end it: new live games start again
set -eu
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

usage="usage: maintenance.sh <ssh host> status|start|drain|end [minutes]"
host=${1:?$usage}
action=${2:?$usage}
notice=${3:-${NOTICE_MINUTES:-5}}
poll_seconds=${POLL_SECONDS:-15}

case $action in status | start | drain | end) ;; *) die "$usage" ;; esac
case $notice in '' | *[!0-9]*) die "minutes must be a whole number: $notice" ;; esac

# The api answers /internal/maintenance only from inside its container.
request() {
  in_stack "$host" "docker compose exec -T -e METHOD=$1 -e BODY='${2:-}' api node -" \
    <"$infra_dir/scripts/maintenance-request.js"
}

# ssh's own failure is 255: a server without the stack yet only fails cd.
api_running() {
  running=$(in_stack "$host" "docker compose ps --status running --quiet api" 2>/dev/null) ||
    [ $? != 255 ] || die "can't reach $host"
  [ -n "$running" ]
}

# A number from the api's answer.
field() {
  echo "$2" | sed -n "s/.*\"$1\":\([0-9]*\).*/\1/p"
}

announce() {
  if ! out=$(request PUT "{\"minutes\":$1}" 2>&1); then
    case $out in
      404*) die "the api on $host is older than maintenance - deploy with FORCE=1 this once" ;;
      *) die "$out" ;;
    esac
  fi
  echo "$out"
}

drain() {
  announce "$notice" >/dev/null
  trap 'die "stopped waiting - maintenance is still on, no new live games. Run this again to wait, or end it: scripts/maintenance.sh $host end"' INT TERM
  echo "maintenance announced on $host: no new live games from now"
  while :; do
    status=$(request GET)
    # An api restarted meanwhile has forgotten it.
    case $status in *'"startsAt":null'*) status=$(announce 0) ;; esac
    seconds=$(field secondsToStart "$status")
    games=$(field liveGames "$status")
    if [ "${seconds:-0}" = 0 ] && [ "$games" = 0 ]; then
      echo "maintenance has begun, and no live games are left"
      return
    elif [ "${seconds:-0}" != 0 ]; then
      echo "$games live game(s) on; it begins in $(((seconds + 59) / 60)) minute(s)"
    else
      echo "waiting for $games live game(s) to finish"
    fi
    sleep "$poll_seconds"
  done
}

if ! api_running; then
  echo "the api isn't running on $host - no games to wait for"
  exit 0
fi

case $action in
  status) request GET ;;
  start) announce "$notice" ;;
  drain) drain ;;
  end) request DELETE && echo "maintenance ended on $host" ;;
esac
