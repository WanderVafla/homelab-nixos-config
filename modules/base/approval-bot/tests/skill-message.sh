# A message about a changed skill goes to the owner's topic, with its buttons.
# Usage: skill-message.sh <skill-watch.sh>
set -euo pipefail

STATE_DIR=$(mktemp -d)
export APPROVAL_CHAT_ID=-100 APPROVAL_THREAD_ID=90
export SKILLS_DIR="$STATE_DIR/none" BUNDLED_SKILLS="$STATE_DIR/none" PROTECTED_SKILLS="" HERMES_UID=2000

# shellcheck source=/dev/null
source "$1"
mkdir -p "$SKILL_STATE/reported"

# Stand-ins for the functions that approval-bot.sh provides.
read_file() { cat "$1" 2>/dev/null || true; }
send() { sent=("$@"); }

report_skill notes -
[[ ${sent[0]} == -100 && ${sent[1]} == *notes* && ${sent[3]:-} == 90 ]]
jq -e '.inline_keyboard[0] | length == 2' <<<"${sent[2]}"
