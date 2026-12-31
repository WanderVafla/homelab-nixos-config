# Create the agent's account and token, and protect main. Safe to run again at any time.
#
# Settings (OWNER, REPOSITORY, AGENT, AGENT_EMAIL, AGENT_TOKEN_FILE, AGENT_FILES, API) and
# STATE_DIRECTORY come from the systemd unit.

OWNER_TOKEN_FILE="$STATE_DIRECTORY/token"
repo_path="/repos/$OWNER/$REPOSITORY"

main_is_protected=
trap 'if [[ $? != 0 && -z $main_is_protected ]]; then
  echo "main in Forgejo may be UNPROTECTED: Hermes could push anything to it"
fi' EXIT

# Print the HTTP status. The token goes through a file descriptor, never through the arguments.
status_of() { # token_file method path [json]
  local body=()
  if [[ -n ${4:-} ]]; then body=(--json "$4"); fi
  curl --silent --show-error --output /dev/null --write-out '%{http_code}' --request "$2" \
    --config <(printf 'header = "Authorization: token %s"\n' "$(<"$1")") "${body[@]}" "$API$3"
}

as_owner() { # method path json
  local status
  status=$(status_of "$OWNER_TOKEN_FILE" "$@")
  if [[ $status != 2?? ]]; then
    echo "$1 $2: HTTP $status" >&2
    return 1
  fi
}

# Make a new token if there is none or Forgejo does not know it (any more).
ensure_token() { # account file scopes
  if [[ -s $2 && $(status_of "$2" GET "$repo_path") != 401 ]]; then return; fi
  forgejo admin user generate-access-token --username "$1" --raw --scopes "$3" \
    --token-name "homelab-config-$(date +%s)" >"$2.tmp"
  mv "$2.tmp" "$2"
}

# Forgejo reports that it started before it listens.
curl --silent --fail --output /dev/null --retry 60 --retry-delay 1 --retry-all-errors "${API%/v1}/healthz"

ensure_token "$OWNER" "$OWNER_TOKEN_FILE" write:repository
case $(status_of "$OWNER_TOKEN_FILE" GET "$repo_path") in
  200) ;;
  404)
    echo "$OWNER/$REPOSITORY does not exist yet; push it, then restart this service"
    exit 0
    ;;
  *)
    echo "cannot read $OWNER/$REPOSITORY" >&2
    exit 1
    ;;
esac

# main is protected first, so a new agent account never has access to an unprotected one.
#
# The rule is a pattern that matches only "main". Anyone who can write may rename a branch, and
# Forgejo renames a rule with the exact name along with it, which leaves the next main unprotected.
# A branch that a pattern protects cannot be renamed.
RULE='mai[n]'
rules="$repo_path/branch_protections"
protection=$(jq --null-input --arg rule "$RULE" --arg owner "$OWNER" --arg files "$AGENT_FILES" '{
  rule_name: $rule,
  apply_to_admins: true,
  enable_push: true,
  enable_push_whitelist: true,
  push_whitelist_usernames: [$owner],
  push_whitelist_deploy_keys: false,
  enable_merge_whitelist: true,
  merge_whitelist_usernames: [$owner],
  unprotected_file_patterns: $files
}')
if [[ $(status_of "$OWNER_TOKEN_FILE" GET "$rules/mai%5Bn%5D") == 404 ]]; then
  as_owner POST "$rules" "$protection"
else
  as_owner PATCH "$rules/mai%5Bn%5D" "$protection"
fi
# An exact rule would win over the pattern. It goes only now, so main is protected all the time.
if [[ $(status_of "$OWNER_TOKEN_FILE" GET "$rules/main") != 404 ]]; then
  as_owner DELETE "$rules/main"
fi

# Ask Forgejo which rule is in force: another pattern could win too, and main could be missing.
in_force=$(curl --silent --show-error --fail \
  --config <(printf 'header = "Authorization: token %s"\n' "$(<"$OWNER_TOKEN_FILE")") \
  "$API$repo_path/branches/main" | jq --raw-output .effective_branch_protection_name)
if [[ $in_force != "$RULE" ]]; then
  echo "the rule in force for main is \"$in_force\" instead of \"$RULE\"" >&2
  exit 1
fi
main_is_protected=1

# Restricted: the account sees only what it is given explicitly.
if ! forgejo admin user list | awk -v name="$AGENT" '$2 == name { found = 1 } END { exit !found }'; then
  forgejo admin user create --restricted --username "$AGENT" --email "$AGENT_EMAIL" \
    --random-password --must-change-password=false >/dev/null
fi
as_owner PUT "$repo_path/collaborators/$AGENT" '{"permission": "write"}'
ensure_token "$AGENT" "$AGENT_TOKEN_FILE" write:repository,write:issue
