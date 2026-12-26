# Start the viewer while the laptop streams its second screen, stop it when the stream is gone.
# Without a stream, keep the browser (IDLE_UNIT) on the display.
# Moonlight waits for a click on its error dialog after a lost connection, and nobody can click
# here, so the viewer is stopped from outside.
#
# Settings (LAPTOP, PORT, VIEWER_UNIT, IDLE_UNIT) are prepended by the Nix module.

MAX_MISSES=3
misses=0

streaming() { timeout 3 bash -c "exec 3<>/dev/tcp/$LAPTOP/$PORT" 2>/dev/null; }

while true; do
  if streaming; then
    misses=0
    # Does nothing if the viewer already runs; otherwise also stops the browser (Conflicts=).
    systemctl start "$VIEWER_UNIT" || true
  elif systemctl is-active --quiet "$VIEWER_UNIT"; then
    misses=$((misses + 1))
    if ((misses >= MAX_MISSES)); then
      systemctl stop "$VIEWER_UNIT" || true
      misses=0
    fi
  else
    # Also brings the browser back after it was closed or crashed.
    systemctl start "$IDLE_UNIT" || true
  fi
  sleep 3
done
