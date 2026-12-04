# shellcheck shell=sh
# Sourced by the scripts beside it.

BACKUP_DIR=${BACKUP_DIR:-/backups}
RCLONE_REMOTE=${RCLONE_REMOTE:-}

log() {
  echo "[$(basename "$0" .sh)] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"
}

die() {
  log "FAILED: $*" >&2
  exit 1
}

# backup.sh names each by its UTC time, so newest first is name order.
backups_newest_first() {
  # shellcheck disable=SC2012 # backup.sh's own names, without spaces
  ls -1 "$BACKUP_DIR"/cchess-*.dump 2>/dev/null | sort -r
}

newest_backup() {
  backups_newest_first | head -n 1
}
