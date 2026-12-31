# Remembers that something does not work, in a file that the approval bot reads and that disappears
# with the next success. "since" stays the time of the first failure in a row.

record_outage() { # file message
  local since
  since=$(jq -er .since "$1" 2>/dev/null) || since=$(date -Is)
  jq -n --arg since "$since" --arg message "$(head -c 500 <<<"$2")" \
    '{since: $since, message: $message}' >"$1.tmp"
  chmod 0644 "$1.tmp"
  mv "$1.tmp" "$1"
}
