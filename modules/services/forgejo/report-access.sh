# Run forgejo-hermes-access and remember a failure for the approval bot. The unit itself never fails:
# a failed unit makes the health check roll back every deploy, also one that would repair this.
#
# Settings (ERROR_FILE) and outage.sh are prepended by the Nix module.

if output=$(forgejo-hermes-access 2>&1); then
  echo "$output"
  rm -f "$ERROR_FILE"
else
  echo "$output" >&2
  record_outage "$ERROR_FILE" "$output"
fi
