# Stands in for curl in front of the Telegram Bot API. It keeps every accepted message in
# $FAKE_DIR/sent and, like Telegram, answers errors with exit code 0 and "ok": false.
# While $FAKE_DIR/refuse exists, every message is refused.
method=$(sed -n 's|.*/\([A-Za-z]*\)".*|\1|p')
body=${*: -1}

if [[ $method != sendMessage ]]; then
  sleep 0.2
  echo '{"ok": true, "result": []}'
elif [[ -e $FAKE_DIR/refuse ]]; then
  touch "$FAKE_DIR/refused"
  echo '{"ok": false, "description": "Too Many Requests"}'
elif jq -e '(.reply_markup // {} | type == "object") and (.message_thread_id // 0 | type == "number")' \
  <<<"$body" >/dev/null; then
  jq -c . <<<"$body" >>"$FAKE_DIR/sent"
  echo '{"ok": true, "result": {}}'
else
  echo '{"ok": false, "description": "Bad Request: object expected as reply markup"}'
fi
