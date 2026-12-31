# Runs before every start of Forgejo, while nothing uses the database.
#
# Settings (VERSION, DATABASE, COPY_DIR, ROLLBACK_MINUTES) are prepended by the Nix module.
# Files in COPY_DIR: running-version, and <version>.db, the database as that version left it. The
# copies are small, and nothing here deletes one.

mkdir -p "$COPY_DIR"
previous=$(cat "$COPY_DIR/running-version" 2>/dev/null || true)
own_copy="$COPY_DIR/$VERSION.db"

is_older() { # version other_version
  [[ $1 != "$2" && $(printf '%s\n' "$1" "$2" | sort --version-sort | head -n 1) == "$1" ]]
}

if [[ -n $previous && $previous != "$VERSION" && -s $DATABASE ]]; then
  if [[ -n $(find "$own_copy" -mmin "-$ROLLBACK_MINUTES" 2>/dev/null) ]]; then
    echo "back from Forgejo $previous to $VERSION: restoring the database from before the update"
    # The replaced database stays, in case the restore was not wanted.
    cp "$DATABASE" "$COPY_DIR/replaced.db"
    cp "$own_copy" "$DATABASE.tmp"
    rm -f "$DATABASE-wal" "$DATABASE-shm" "$DATABASE-journal"
    mv "$DATABASE.tmp" "$DATABASE"
  elif [[ -e $own_copy ]] && is_older "$VERSION" "$previous"; then
    cat >&2 <<MESSAGE
Not started: Forgejo $VERSION is back after $previous ran for more than $ROLLBACK_MINUTES minutes. Choose the database.
Copy from before the update, everything since then is lost:  sudo touch $own_copy
Database of $previous, which $VERSION may refuse:  sudo mv $own_copy $own_copy.old
Then:  sudo systemctl restart forgejo
MESSAGE
    exit 1
  else
    echo "Forgejo $previous is replaced by $VERSION: copying the database"
    sqlite3 "$DATABASE" ".backup '$COPY_DIR/new.tmp'"
    mv "$COPY_DIR/new.tmp" "$COPY_DIR/$previous.db"
  fi
fi

echo "$VERSION" >"$COPY_DIR/running-version.tmp"
mv "$COPY_DIR/running-version.tmp" "$COPY_DIR/running-version"
