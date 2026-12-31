# Open pull requests in the homelab repository and read their state.
#
# Settings (API, TOKEN_FILE) are prepended by the Nix module.

usage() {
  cat <<'USAGE'
usage:
  homelab-pr create <title>   open a pull request from the current, pushed branch; description on stdin
  homelab-pr list             open pull requests
  homelab-pr view <number>    state, description and comments of one pull request
USAGE
}

api() { # method path [json]
  local body=() response status
  if [[ -n ${3:-} ]]; then body=(--json "$3"); fi
  # The token goes through a file descriptor: arguments are visible to every process.
  response=$(curl --silent --show-error --max-time 30 --request "$1" --write-out '\n%{http_code}' \
    --config <(printf 'header = "Authorization: token %s"\n' "$(<"$TOKEN_FILE")") \
    "${body[@]}" "$API$2")
  status=${response##*$'\n'}
  response=${response%$'\n'*}
  if [[ $status != 2?? ]]; then
    echo "homelab-pr: HTTP $status: $(jq -r '.message? // empty' <<<"$response" 2>/dev/null)" >&2
    return 1
  fi
  printf '%s\n' "$response"
}

case "${1:-}:$#" in
  create:2)
    branch=$(git symbolic-ref --short HEAD)
    api POST /pulls "$(jq -n --arg title "$2" --arg head "$branch" --rawfile body /dev/stdin \
      '{$title, $head, $body, base: "main"}')" | jq '{number, title, state, html_url}'
    ;;
  list:1)
    api GET '/pulls?state=open&limit=50' | jq -c '.[] | {number, title, branch: .head.ref, author: .user.login}'
    ;;
  view:2)
    if [[ ! $2 =~ ^[1-9][0-9]*$ ]]; then
      usage >&2
      exit 2
    fi
    pull=$(api GET "/pulls/$2")
    comments=$(api GET "/issues/$2/comments")
    jq --argjson comments "$comments" '{number, title, state, merged, mergeable, branch: .head.ref,
      merge_commit_sha, html_url, body, comments: [$comments[] | {author: .user.login, body}]}' <<<"$pull"
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
