#!/usr/bin/env nix-shell
#!nix-shell -i bash -p "python3.withPackages (ps: [ ps.markdown ps.pyyaml ps.networkx ])" rsync
# Copy the notes of the graph from the Obsidian vault on this laptop to the server.
# Only the notes that appear in the graph are copied, with their vault folders. The server
# builds graph.json from them (see default.nix). Run on the laptop: the repo is public and the
# notes never enter git.
#
#   ./publish.sh              copy the notes to the server
#   ./publish.sh --local DIR  build the page into DIR for a local preview
#                             (python3 -m http.server -d DIR 8765)
#
# Settings (environment): NOTES_VAULT, NOTES_MOC, NOTES_TAG, NOTES_HOST.
# NOTES_MOC and NOTES_TAG must match moc and tag in default.nix.
set -euo pipefail

vault="${NOTES_VAULT:-$HOME/Documents/Valut/SyncLive}"
moc="${NOTES_MOC:-0 MOC_AI}"
tag="${NOTES_TAG:-topic/ai}"
host="${NOTES_HOST:-homelab}"       # SSH host alias of the server
remote_dir="notes-graph/notes"      # notesOnHost in default.nix, relative to the owner's home

here="$(dirname "$(readlink -f "$0")")"

# build OUT_JSON [extra build_graph.py args...]
build() {
  local out="$1"
  shift
  python3 "$here/build/build_graph.py" "$vault" "$moc" "$tag" "$out" \
    --names "$here/build/cluster-names.json" "$@"
}

if [[ "${1:-}" == "--local" ]]; then
  out="${2:?usage: publish.sh --local DIR}"
  mkdir -p "$out"
  cp -r "$here/site/." "$out/"
  build "$out/data/graph.json"
  echo "Preview: python3 -m http.server -d '$out' 8765"
  exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# The build here only lists the graph's notes; the server builds its own graph.json.
build "$tmp/graph.json" --list-files "$tmp/files.txt"

stage="$tmp/notes"
mkdir -p "$stage"
rsync -a --files-from="$tmp/files.txt" "$vault/" "$stage/"
# Written last and copied with the notes: its change tells the server to rebuild.
date -Is > "$stage/.published"

# --delete drops notes that left the graph since the last publish.
rsync -a --delete --mkpath --chmod=D755,F644 "$stage/" "$host:$remote_dir/"
echo "Copied $(wc -l < "$tmp/files.txt") notes to $host:~/$remote_dir"
