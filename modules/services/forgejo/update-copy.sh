# Runs before every start of Forgejo, while nothing uses the database.
#
# Settings (VERSION, DATABASE, COPY_DIR, ROLLBACK_MINUTES) are prepended by the Nix module.
# Files in COPY_DIR: running-version, and <version>.db, the database as that version left it.

mkdir -p "$COPY_DIR"
previous=$(cat "$COPY_DIR/running-version" 2>/dev/null || true)
own_copy="$COPY_DIR/$VERSION.db"

if [[ -n $previous && $previous != "$VERSION" && -s $DATABASE ]]; then
  if [[ -n $(find "$own_copy" -mmin "-$ROLLBACK_MINUTES" 2>/dev/null) ]]; then
    echo "back from Forgejo $previous to $VERSION: restoring the database from before the update"
    # The replaced database stays, in case the restore was not wanted.
    cp "$DATABASE" "$COPY_DIR/replaced.db"
    cp "$own_copy" "$DATABASE.tmp"
    rm -f "$DATABASE-wal" "$DATABASE-shm" "$DATABASE-journal"
    mv "$DATABASE.tmp" "$DATABASE"
  else
    echo "Forgejo $previous is replaced by $VERSION: copying the database"
    # Only the last update can be undone.
    rm -f "$COPY_DIR"/*.db "$COPY_DIR"/*.tmp
    sqlite3 "$DATABASE" ".backup '$COPY_DIR/$previous.db.tmp'"
    mv "$COPY_DIR/$previous.db.tmp" "$COPY_DIR/$previous.db"
  fi
fi

echo "$VERSION" >"$COPY_DIR/running-version.tmp"
mv "$COPY_DIR/running-version.tmp" "$COPY_DIR/running-version"
