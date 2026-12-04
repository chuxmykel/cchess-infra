#!/bin/sh
# Restores a dump over the database: every table dropped and recreated from
# it. Stop the api first (README, "Backups").
#
#   restore.sh latest | <file name>
set -eu
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

choice=${1:?usage: restore.sh latest|<file name>}

if [ "$choice" = latest ]; then
  file=$(newest_backup)
  [ -n "$file" ] || die "no backups in $BACKUP_DIR"
else
  file="$BACKUP_DIR/$(basename "$choice")"
fi
[ -f "$file" ] || die "no such backup: $file"

log "restoring $(basename "$file") into $PGDATABASE"
pg_restore --clean --if-exists --no-owner --single-transaction --dbname="$PGDATABASE" "$file"
log "done"
