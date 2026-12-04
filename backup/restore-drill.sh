#!/bin/sh
# Restores the newest backup - off-site when $RCLONE_REMOTE is set - into a
# throwaway database beside the real one, checks it against the real one,
# and drops it (README, "The restore drill").
#
#   restore-drill.sh
set -eu
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

DRILL_DB=${DRILL_DB:-cchess_restore_drill}
work=$(mktemp -d)
export PGOPTIONS='-c client_min_messages=warning'

cleanup() {
  dropdb --if-exists "$DRILL_DB" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

query() {
  psql -d "$1" -tAc "$2"
}

# Sets file and name.
fetch_newest_backup() {
  if [ -n "$RCLONE_REMOTE" ]; then
    name=$(rclone lsf --include 'cchess-*.dump' "$RCLONE_REMOTE" | sort | tail -n 1)
    [ -n "$name" ] || die "no backups in $RCLONE_REMOTE"
    file="$work/$name"
    rclone copyto "$RCLONE_REMOTE/$name" "$file"
    log "fetched $name from $RCLONE_REMOTE"
  else
    file=$(newest_backup)
    [ -n "$file" ] || die "no backups in $BACKUP_DIR"
    name=$(basename "$file")
    log "no RCLONE_REMOTE: drilling the copy on this server, $name"
  fi
}

restore_into_drill_db() {
  dropdb --if-exists "$DRILL_DB"
  createdb "$DRILL_DB"
  started=$(date +%s)
  pg_restore --no-owner --single-transaction --dbname="$DRILL_DB" "$file" || die "pg_restore of $name"
  seconds=$(($(date +%s) - started))
}

check_migrations() {
  live=$(query "$PGDATABASE" 'SELECT count(*) FROM migrations')
  drill=$(query "$DRILL_DB" 'SELECT count(*) FROM migrations')
  [ "$drill" = "$live" ] || die "$drill migrations in the backup, $live in the database"
}

# Some rows, and no more than there are now.
check_rows() {
  live=$(query "$PGDATABASE" "SELECT count(*) FROM $1")
  drill=$(query "$DRILL_DB" "SELECT count(*) FROM $1")
  [ "$drill" -le "$live" ] || die "$drill $1 in the backup, more than the $live there are now"
  [ "$live" = 0 ] || [ "$drill" -gt 0 ] || die "no $1 in the backup, $live in the database"
  log "$1: $drill in the backup, $live now"
}

fetch_newest_backup
restore_into_drill_db
check_migrations
check_rows users
check_rows games
newest=$(query "$DRILL_DB" "SELECT coalesce(max(\"createdAt\")::text, 'none') FROM games")
log "passed: $name restored in ${seconds}s; its newest game is from $newest"
