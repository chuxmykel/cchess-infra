#!/bin/sh
# Dumps the database to $BACKUP_DIR, keeps the newest $BACKUP_KEEP, and
# copies each to $RCLONE_REMOTE when set (README, "Backups").
#
#   backup.sh          one backup now
#   backup.sh --loop   one a day at $BACKUP_HOUR UTC, a restore drill after it
#                      on day $RESTORE_DRILL_DAY, each night pinging
#                      $BACKUP_PING_URL (or its /fail)
set -eu
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

BACKUP_KEEP=${BACKUP_KEEP:-7}
BACKUP_HOUR=${BACKUP_HOUR:-3}
RESTORE_DRILL_DAY=${RESTORE_DRILL_DAY-1}
BACKUP_PING_URL=${BACKUP_PING_URL:-}

backup_once() {
  name="cchess-$(date -u +%Y%m%dT%H%M%SZ).dump"
  partial="$BACKUP_DIR/.$name.partial"
  pg_dump --format=custom --no-owner --file="$partial" || { rm -f "$partial"; die "pg_dump"; }
  mv "$partial" "$BACKUP_DIR/$name"
  log "wrote $name ($(du -h "$BACKUP_DIR/$name" | cut -f1))"
  copy_offsite "$name"
  remove_old_backups
}

# The bucket's own lifecycle rule prunes the copies there.
copy_offsite() {
  [ -n "$RCLONE_REMOTE" ] || return 0
  rclone copyto "$BACKUP_DIR/$1" "$RCLONE_REMOTE/$1"
  log "copied $1 to $RCLONE_REMOTE"
}

remove_old_backups() {
  backups_newest_first | tail -n "+$((BACKUP_KEEP + 1))" | while read -r old; do
    rm -f "$old"
    log "removed $(basename "$old")"
  done
}

seconds_until_backup_hour() {
  now=$(date -u +%s)
  next=$(date -u -d "$(date -u +%Y-%m-%d) $(printf %02d "$BACKUP_HOUR"):00:00" +%s)
  [ "$next" -gt "$now" ] || next=$((next + 86400))
  echo $((next - now))
}

is_drill_day() {
  [ -n "$RESTORE_DRILL_DAY" ] && [ "$(date -u +%d | sed 's/^0//')" = "$RESTORE_DRILL_DAY" ]
}

# $1: "" when the night passed, "/fail" when not. A ping that doesn't get
# through is only logged.
ping_healthcheck() {
  [ -n "$BACKUP_PING_URL" ] || return 0
  wget -q -T 10 -O /dev/null "$BACKUP_PING_URL$1" || log "couldn't ping $BACKUP_PING_URL$1"
}

# Each night's backup is a process of its own: sh ignores set -e in a
# function called with ||, so a failed pg_dump would go on as a backup.
nightly() {
  log "daily at $BACKUP_HOUR:00 UTC, keeping $BACKUP_KEEP"
  while true; do
    sleep "$(seconds_until_backup_hour)"
    result=
    "$0" || { log "FAILED"; result=/fail; }
    if is_drill_day; then restore-drill.sh || result=/fail; fi
    ping_healthcheck "$result"
  done
}

if [ "${1:-}" = --loop ]; then
  nightly
else
  backup_once
fi
