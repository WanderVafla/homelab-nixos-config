# Agent skills

Hermes's own skills, one folder per skill: `<name>/SKILL.md`, plus other `.md` files if needed.
Markdown files in these folders are the only files the agent may push to `main` by itself, without the owner's approval.
`../agent-skills.nix` installs every `.md` file of every folder into `~/.hermes/skills/<name>/`.

Names must not match the owner's skills in `modules/base/hermes-policy/skills/`.
Folder and file names: only letters, digits and `.` `_` `-`, and no dot or dash at the start.
Anything else here, this file included, needs the owner's approval.
