# Create the owner's account and register the SSH keys. Safe to run again after a crash halfway.
#
# Settings (OWNER, EMAIL, KEYS_FILE, API) and STATE_DIRECTORY come from the systemd unit.

password_file="$STATE_DIRECTORY/password"

api() { # path [curl arguments]
  local path=$1
  shift
  curl --silent --show-error --fail --user "$OWNER:$password" "$@" "$API$path"
}

if [[ ! -s $password_file ]]; then
  head -c 18 /dev/urandom | base64 >"$password_file.tmp"
  mv "$password_file.tmp" "$password_file"
fi
password=$(<"$password_file")

# Forgejo reports that it started before it listens.
curl --silent --fail --output /dev/null --retry 60 --retry-delay 1 --retry-all-errors "${API%/v1}/healthz"

if ! forgejo admin user list | grep --quiet --word-regexp "$OWNER"; then
  forgejo admin user create --admin --username "$OWNER" --email "$EMAIL" \
    --password "$password" --must-change-password=false
fi

registered=$(api /user/keys | jq --raw-output '.[].key')
while read -r type key comment; do
  [[ -n $type ]] || continue
  if ! grep --quiet --fixed-strings "$key" <<<"$registered"; then
    jq --null-input --arg title "${comment:-key}" --arg key "$type $key" '{$title, $key}' |
      api /user/keys --json @- --output /dev/null
  fi
done <"$KEYS_FILE"

touch "$STATE_DIRECTORY/done"
