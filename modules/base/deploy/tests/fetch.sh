# Failed fetches are recorded, end in time and are forgotten after the next success. A branch that
# does not contain the running commit is refused.
# Usage: fetch.sh <deploy/outage.sh> <deploy/fetch.sh> <silent_server.py>
set -euo pipefail

work=$(mktemp -d)
export HOME="$work" GIT_CONFIG_NOSYSTEM=1
git config --global user.name test
git config --global user.email test@example.org
git config --global init.defaultBranch main

STATE_DIR="$work/state"
BRANCH=main
UPLOAD_PACK=git-upload-pack
FETCH_TIMEOUT=2
mkdir "$STATE_DIR"
# shellcheck source=/dev/null
source "$1"
# shellcheck source=/dev/null
source "$2"

fail() { echo "FAILED: $*" >&2; exit 1; }
message() { jq -r .message "$FETCH_ERROR_FILE"; }

git init --quiet "$work/origin"
git -C "$work/origin" commit --quiet --allow-empty -m first

python3 "$3" "$work/port" &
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
expect_time_limit "first fetch"
since=$(jq -r .since "$FETCH_ERROR_FILE")
sleep 1
if sync_repo; then fail "second try succeeded"; fi
[[ $(jq -r .since "$FETCH_ERROR_FILE") == "$since" ]] || fail "the start of the outage changed"

REMOTE="file://$work/origin"
first=$(git -C "$work/origin" rev-parse HEAD)
[[ $(sync_repo) == "$first" ]] || fail "wrong commit"
[[ ! -e $FETCH_ERROR_FILE ]] || fail "the error was not cleared"

REMOTE=$silent
expect_time_limit fetch

REMOTE="file://$work/missing"
if sync_repo; then fail "a missing repository was fetched"; fi
[[ $(message) == *"$work/missing"* ]] || fail "unexpected message: $(message)"

expect_refused() { # what
  if sync_repo; then fail "$1 was accepted"; fi
  [[ $(message) == *"does not contain the running commit"* ]] || fail "$1: $(message)"
  [[ $(git -C "$REPO" rev-parse "$SOURCE_REF") == "$newest" ]] || fail "$1 moved the accepted branch"
}

REMOTE="file://$work/origin"
git -C "$work/origin" commit --quiet --allow-empty -m second
newest=$(sync_repo)
echo "$newest" >"$DEPLOYED_FILE"
[[ $(sync_repo) == "$newest" ]] || fail "the running commit was refused"
git -C "$work/origin" reset --quiet --hard "$first"
expect_refused "an older branch"
git -C "$work/origin" commit --quiet --allow-empty -m other
expect_refused "a rewritten branch"
git -C "$work/origin" reset --quiet --hard "$newest"
git -C "$work/origin" commit --quiet --allow-empty -m third
[[ $(sync_repo) == "$(git -C "$work/origin" rev-parse HEAD)" ]] || fail "a newer branch was refused"
[[ ! -e $FETCH_ERROR_FILE ]] || fail "the refusal was not cleared"
echo "all fetch tests passed"
