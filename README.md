# homelab-nixos-config

NixOS flake for `homelab-server`.

- `modules/base/` — lifeline layer: SSH, Tailscale, firewall, watchdog, admin user, deployer, hermes container.
- `modules/system/` — general system settings.
- `modules/hermes/` — Hermes agent settings, evaluated inside the hermes container.
  `modules/hermes/agent-skills/` holds the agent's own skills (Markdown only).
- `modules/base/hermes-policy/` — the agent's instructions (AGENTS.md, SOUL.md, the owner's
  skills), mounted read-only into the container.
- `modules/services/monitoring/` — Prometheus and Grafana (port 3000, tailnet only). Dashboards are the
  JSON files in `dashboards/`; the Grafana UI cannot save changes to them.
- `modules/base/github-copy/` — copies the deployed commit to `main` on GitHub every 15 minutes, never with force.
- `modules/services/forgejo/` — git server with the owner's projects and this repository (tailnet only): web on
  port 3001, git over SSH on port 2222. The first push to a new repository creates it, private.
- `modules/services/notes-graph/` — graph page of the owner's Obsidian notes, served on port 8080
  (LAN and tailnet). The notes are not in git: `publish.sh` on the laptop copies them to the server.
- `modules/services/phone-hub/` — notification hub (routing, delivery, archive) for the owner's phone and laptop: ntfy keeps
  messages while a device is offline, a small Rust program delivers and archives them (tailnet only).
- `modules/services/display/` — what the display connected to the server shows: the laptop's virtual
  second monitor while the laptop streams it (Moonlight), otherwise a browser that is used
  with the laptop's mouse and keyboard.
- `secrets/` — agenix recipients and encrypted secrets.

## Deploying

The source is `vladyslav/homelab-nixos-config` in Forgejo on the server; GitHub has only a copy of
the deployed commit, and nothing pushed there reaches the server. The owner pushes and merges to `main`; the agent
may push only its own Markdown skills (`modules/services/forgejo/hermes-access.nix`).

`homelab-deploy` on the server applies the newest `main` every 5 minutes, or at once when a file
appears in `/var/lib/homelab-deploy-trigger/`. It checks invariants, runs `nix flake check`, activates
with `test`, runs a health check, then promotes the new generation or rolls back.

Any change waits for the owner (Telegram button or `sudo homelab-deploy approve`), except the
agent's skills, `modules/hermes/agent-skills/<name>/<file>.md` with plain names
(`modules/base/deploy/agent-files.sh`): Nix in the container config runs as root there and could
read the secrets mounted into the container.

A `main` without the running commit (older or rewritten) is refused and reported. To go back, revert
the commit in `main`. If the source is really meant to be replaced:
`sudo rm /var/lib/homelab-deploy/deployed-rev`, then approve as usual.
