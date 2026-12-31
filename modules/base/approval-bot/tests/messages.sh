# Messages reach the owner's topic: a failed deploy, also when Telegram refuses the first attempts,
# and a long time without updates from Forgejo, once when it is noticed and once when it is over.
# Usage: messages.sh <skill-watch.sh> <approval-bot.sh>, with the fake curl first in PATH.
set -euo pipefail

work=$(mktemp -d)
export FAKE_DIR="$work/fake"
mkdir -p "$FAKE_DIR" "$work/state" "$work/deploy"
touch "$FAKE_DIR/refuse"
echo '{"state": "failed", "rev": "1234567890", "message": "build failed", "time": "t1"}' \
  >"$work/deploy/status.json"

{
  cat <<SETTINGS
STATE_DIR="$work/state"
DEPLOY_STATE_DIR="$work/deploy"
ACCESS_ERROR_FILE="$work/access.json"
GITHUB_COPY_ERROR_FILE="$work/github-copy.json"
SKILLS_DIR="$work/no-skills"
BUNDLED_SKILLS="$work/no-skills"
PROTECTED_SKILLS=""
HERMES_UID=2000
APPROVAL_THREAD_ID=90
SETTINGS
  cat "$1" "$2"
} >"$work/bot.sh"

APPROVAL_BOT_TOKEN=test APPROVAL_CHAT_ID=-100 APPROVAL_OWNER_ID=1 \
  bash -euo pipefail "$work/bot.sh" 2>"$work/log" &
bot=$!
trap 'kill "$bot" 2>/dev/null || true; cat "$work/log" >&2' EXIT

wait_for() { # file
  for _ in $(seq 100); do
    if [[ -e $1 ]]; then return; fi
    sleep 0.1
  done
  echo "timeout waiting for $1" >&2
  exit 1
}

wait_for "$FAKE_DIR/refused"
if [[ -e $work/state/reported-status ]]; then
  echo "a refused message was recorded as delivered" >&2
  exit 1
fi

rm "$FAKE_DIR/refuse"
wait_for "$work/state/reported-status"
sleep 1
jq -es 'length == 1 and .[0].message_thread_id == 90 and (.[0].text | contains("build failed"))
  and (.[0] | has("reply_markup") | not)' "$FAKE_DIR/sent"

# A short outage stays silent, a long one is reported.
echo "{\"since\": \"$(date -Is)\", \"message\": \"no route\"}" >"$work/deploy/fetch-error.json"
sleep 1
if [[ -e $work/state/notified-fetch-error ]]; then
  echo "a short outage was reported" >&2
  exit 1
fi
echo "{\"since\": \"$(date -Is -d '1 hour ago')\", \"message\": \"HTTP 401\"}" \
  >"$work/deploy/fetch-error.json"
wait_for "$work/state/notified-fetch-error"
rm "$work/deploy/fetch-error.json"
sleep 2
jq -es 'length == 3 and all(.message_thread_id == 90) and (.[1].text | contains("HTTP 401"))
  and (.[2].text | contains("снова"))' "$FAKE_DIR/sent"

# The copy on GitHub: an outage of half an hour stays silent, a longer one is reported.
echo "{\"since\": \"$(date -Is -d '30 minutes ago')\", \"message\": \"refused\"}" >"$work/github-copy.json"
sleep 1
[[ ! -e $work/state/notified-github-copy-error ]]
echo "{\"since\": \"$(date -Is -d '2 hours ago')\", \"message\": \"refused\"}" >"$work/github-copy.json"
wait_for "$work/state/notified-github-copy-error"
jq -es 'length == 4 and .[3].message_thread_id == 90 and (.[3].text | contains("GitHub") and contains("refused"))' \
  "$FAKE_DIR/sent"

# Rights in Forgejo that were not applied are reported at once.
echo "{\"since\": \"$(date -Is)\", \"message\": \"main may be UNPROTECTED\"}" >"$work/access.json"
wait_for "$work/state/notified-access-error"
jq -es 'length == 5 and (.[4].text | contains("UNPROTECTED"))' "$FAKE_DIR/sent"
