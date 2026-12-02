# Notes graph

A page with the graph of the owner's Obsidian notes on one topic (a MOC), in the style of
Obsidian's graph view. Clicking a node slides the note in from the left.

Served at `http://homelab-server:8080` on the LAN and over Tailscale.

## Layout

- `default.nix` — the `notes-graph` NixOS container. A service builds `graph.json` from the
  copied notes; nginx serves `site/` from the Nix store and `graph.json` next to it.
- `site/` — the static page, plain JavaScript without external dependencies.
- `build/` — builds `graph.json` from a vault: nodes, links, rendered note HTML, colour
  clusters. `cluster-names.json` holds the legend names of the clusters.
- `publish.sh` — runs on the laptop: copies the graph's notes to the server over SSH.

## Publishing

Temporary setup for this site: the server keeps a copy of only the notes that appear in the
graph, in `~/notes-graph/notes` of the owner's login (mounted read-only into the container).
The repository is public and the notes stay out of it. After editing notes, run on the laptop:

```sh
modules/services/notes-graph/publish.sh
```

It copies the notes (and removes ones that left the graph), then rewrites `.published`; the
container sees the change and rebuilds `graph.json`.

Local preview without the server:

```sh
modules/services/notes-graph/publish.sh --local /tmp/notes-graph
python3 -m http.server -d /tmp/notes-graph 8765
```

Another vault: set `NOTES_VAULT` (and `NOTES_HOST` for the SSH host alias, default `homelab`).
Another MOC or tag: change `moc` and `tag` in `default.nix` and set `NOTES_MOC`, `NOTES_TAG`.
