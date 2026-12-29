#!/usr/bin/env bash
# Back up the in-cluster PostgreSQL to a compressed file, verify it, and keep
# only the newest N backups. A classic ops script.
#
#   scripts/db-backup.sh                       # namespace taskflow, keep 7
#   NAMESPACE=taskflow-prod KEEP=14 scripts/db-backup.sh
#
# Restore (try it on kind!):
#   gunzip -c backups/<file>.sql.gz | kubectl -n taskflow exec -i statefulset/postgres -- psql -U taskflow -d taskflow
#
# Remember: a backup you have never restored is not a backup, it's a hope.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

NS="${NAMESPACE:-taskflow}"
KEEP="${KEEP:-7}"
DEST="${BACKUP_DIR:-$(repo_root)/backups}"
require_cmd kubectl gzip

[[ "$KEEP" =~ ^[0-9]+$ && "$KEEP" -ge 1 ]] || die "KEEP must be a positive number"
mkdir -p "$DEST"
file="$DEST/taskflow-$NS-$(date -u +%Y%m%dT%H%M%SZ).sql.gz"

info "dumping database from $NS/postgres-0"
# --clean --if-exists: the dump can be restored over an existing database.
# pipefail (set above) makes the whole pipeline fail if pg_dump fails, so we
# never keep a truncated file that only *looks* like a backup.
if ! kubectl -n "$NS" exec statefulset/postgres -- \
  pg_dump -U taskflow -d taskflow --clean --if-exists --no-owner | gzip -9 >"$file"; then
  rm -f "$file"
  die "backup failed"
fi

gzip -t "$file" || die "backup file is corrupt: $file"
lines="$(gunzip -c "$file" | wc -l)"
((lines > 10)) || die "backup looks empty ($lines lines)"
ok "wrote $file ($(du -h "$file" | cut -f1), $lines lines)"

# Retention: list backups newest first (by modification time), delete all after the first $KEEP.
mapfile -t old < <(find "$DEST" -maxdepth 1 -name "taskflow-$NS-*.sql.gz" -printf '%T@ %p\n' \
  | sort -rn | tail -n +"$((KEEP + 1))" | cut -d' ' -f2-)
for f in "${old[@]}"; do
  rm -f -- "$f"
  info "pruned $(basename "$f")"
done
