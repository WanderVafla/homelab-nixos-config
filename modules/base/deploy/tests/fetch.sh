# Failed fetches are recorded, end in time and are forgotten after the next success.
# Usage: fetch.sh <deploy/fetch.sh> <silent_server.py>
set -euo pipefail

work=$(mktemp -d)
export HOME="$work" GIT_CONFIG_NOSYSTEM=1
git config --global user.name test
git config --global user.email test@example.org
git config --global init.defaultBranch main

STATE_DIR="$work/state"
BRANCH=main
FETCH_TIMEOUT=2
mkdir "$STATE_DIR"
# shellcheck source=/dev/null
source "$1"

fail() { echo "FAILED: $*" >&2; exit 1; }
message() { jq -r .message "$FETCH_ERROR_FILE"; }

git init --quiet "$work/origin"
git -C "$work/origin" commit --quiet --allow-empty -m first

python3 "$2" "$work/port" &
server=$!
trap 'kill "$server"' EXIT
until [[ -s $work/port ]]; do sleep 0.1; done
silent="http://127.0.0.1:$(<"$work/port")/repo.git"

expect_time_limit() { # what
  local start=$SECONDS
  if sync_repo; then fail "$1 from a silent server succeeded"; fi
  ((SECONDS - start < 10)) || fail "$1 was not ended in time"
  [[ $(message) == *"within 2 seconds"* ]] || fail "$1: unexpected message: $(message)"
}

REMOTE=$silent
expect_time_limit clone
since=$(jq -r .since "$FETCH_ERROR_FILE")
sleep 1
if sync_repo; then fail "second try succeeded"; fi
[[ $(jq -r .since "$FETCH_ERROR_FILE") == "$since" ]] || fail "the start of the outage changed"

REMOTE="$work/origin"
[[ $(sync_repo) == "$(git -C "$work/origin" rev-parse HEAD)" ]] || fail "wrong commit"
[[ ! -e $FETCH_ERROR_FILE ]] || fail "the error was not cleared"

git -C "$REPO" remote set-url origin "$silent"
expect_time_limit fetch

git -C "$REPO" remote set-url origin "$work/missing"
if sync_repo; then fail "a missing repository was fetched"; fi
[[ $(message) == *"$work/missing"* ]] || fail "unexpected message: $(message)"
echo "all fetch tests passed"
