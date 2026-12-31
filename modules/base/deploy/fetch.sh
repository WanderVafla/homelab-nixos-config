# Fetches the branch from Forgejo's repository on this server's disk, so it needs no token and works
# while Forgejo is down. A failure stops only the update: it is recorded in fetch-error.json, which
# the approval bot and homelab-deploy-status show, and the server keeps running what it runs.
#
# Settings (REMOTE, UPLOAD_PACK, BRANCH, STATE_DIR, FETCH_TIMEOUT) are prepended by the Nix module.

REPO="$STATE_DIR/repo"
DEPLOYED_FILE="$STATE_DIR/deployed-rev"
FETCH_ERROR_FILE="$STATE_DIR/fetch-error.json"
# The newest accepted commit of the branch; the copy on GitHub is made from it.
SOURCE_REF="refs/remotes/forgejo/$BRANCH"

# Git has no overall time limit. Without one, a fetch that never ends would hold the deploy lock
# forever.
bounded_git() {
  local status=0
  timeout --kill-after=10 "$FETCH_TIMEOUT" git "$@" || status=$?
  # 124: ended by the limit; 137: it had to be killed.
  if ((status == 124 || status == 137)); then
    echo "the fetch did not end within $FETCH_TIMEOUT seconds"
  fi
  return "$status"
}

# A branch without the running commit is older or was rewritten: applying it would undo what the
# server already runs.
contains_deployed() { # rev
  local deployed
  deployed=$(cat "$DEPLOYED_FILE" 2>/dev/null) || return 0
  [[ -n $deployed ]] || return 0
  if ! git -C "$REPO" merge-base --is-ancestor "$deployed" "$1" 2>/dev/null; then
    echo "$BRANCH in Forgejo (${1:0:7}) does not contain the running commit ${deployed:0:7}; push the newer $BRANCH to Forgejo"
    return 1
  fi
}

fetch_branch() {
  local rev
  if [[ ! -d $REPO/.git ]]; then
    git init --quiet --initial-branch="$BRANCH" "$REPO" || return 1
  fi
  bounded_git -C "$REPO" fetch --quiet --no-tags --upload-pack "$UPLOAD_PACK" "$REMOTE" \
    "refs/heads/$BRANCH" || return 1
  rev=$(git -C "$REPO" rev-parse FETCH_HEAD) || return 1
  contains_deployed "$rev" || return 1
  git -C "$REPO" update-ref "$SOURCE_REF" "$rev"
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
    echo "[homelab-deploy] cannot fetch from Forgejo: $output" >&2
    return 1
  fi
  rm -f "$FETCH_ERROR_FILE"
  git -C "$REPO" rev-parse "$SOURCE_REF"
}
