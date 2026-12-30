# Fetches the branch from GitHub. A failure stops only the update: it is recorded in
# fetch-error.json, which the approval bot and homelab-deploy-status show, and the server keeps
# running what it runs.
#
# Settings (REMOTE, BRANCH, STATE_DIR, FETCH_TIMEOUT) are prepended by the Nix module.

REPO="$STATE_DIR/repo"
FETCH_ERROR_FILE="$STATE_DIR/fetch-error.json"

# Git has no overall time limit. Without one, a connection that is accepted but never answered
# would hold the deploy lock forever.
bounded_git() {
  local status=0
  timeout --kill-after=10 "$FETCH_TIMEOUT" git "$@" || status=$?
  # 124: ended by the limit; 137: it had to be killed.
  if ((status == 124 || status == 137)); then
    echo "no complete answer from GitHub within $FETCH_TIMEOUT seconds"
  fi
  return "$status"
}

fetch_branch() {
  if [[ ! -d $REPO/.git ]]; then
    bounded_git clone --quiet "$REMOTE" "$REPO" || return 1
  fi
  bounded_git -C "$REPO" fetch --quiet origin "$BRANCH"
}

# "since" stays the time of the first failure in a row.
record_fetch_error() { # message
  local since
  since=$(jq -r .since "$FETCH_ERROR_FILE" 2>/dev/null) || since=$(date -Is)
  jq -n --arg since "$since" --arg message "$1" '{since: $since, message: $message}' \
    >"$FETCH_ERROR_FILE.tmp"
  chmod 0644 "$FETCH_ERROR_FILE.tmp"
  mv "$FETCH_ERROR_FILE.tmp" "$FETCH_ERROR_FILE"
}

# Fetch the branch and print the newest commit hash.
sync_repo() {
  local output
  if ! output=$(fetch_branch 2>&1); then
    output=$(head -c 500 <<<"$output")
    record_fetch_error "$output"
    echo "[homelab-deploy] cannot fetch from GitHub: $output" >&2
    return 1
  fi
  rm -f "$FETCH_ERROR_FILE"
  git -C "$REPO" rev-parse FETCH_HEAD
}
