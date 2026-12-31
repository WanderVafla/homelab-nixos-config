# Push the accepted main to GitHub. A failure is only recorded: a failed unit would make the
# deployer's health check roll back a good system.
#
# Settings (TARGET, REPO, SOURCE_REF, KEY_COMMENT, ERROR_FILE, PUSH_TIMEOUT) and
# outage.sh are prepended by the Nix module. STATE_DIRECTORY comes from the systemd unit.

key="$STATE_DIRECTORY/key"

# The clone is owned by root, so git needs it listed as safe for this user.
repo_git() { timeout --kill-after=10 "$PUSH_TIMEOUT" git -c safe.directory="$REPO" -C "$REPO" "$@"; }

if [[ ! -s $key.pub ]]; then
  rm -f "$key"
  ssh-keygen -q -t ed25519 -N "" -C "$KEY_COMMENT" -f "$key"
fi

if ! repo_git rev-parse --quiet --verify "$SOURCE_REF" >/dev/null; then
  echo "the deployer has not fetched main from Forgejo yet"
  exit 0
fi

export GIT_SSH_COMMAND="ssh -F none -i $key -o IdentitiesOnly=yes -o BatchMode=yes \
  -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/dev/null -o ConnectTimeout=30"
if output=$(repo_git push --quiet "$TARGET" "$SOURCE_REF:refs/heads/main" 2>&1); then
  rm -f "$ERROR_FILE"
else
  record_outage "$ERROR_FILE" "${output:-no answer from GitHub within $PUSH_TIMEOUT seconds}"
  echo "cannot copy to GitHub: $output" >&2
fi
