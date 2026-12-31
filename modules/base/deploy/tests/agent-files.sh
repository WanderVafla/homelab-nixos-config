# Only plain Markdown files with safe names in a skill folder may change without approval.
# Usage: agent-files.sh <deploy/agent-files.sh> <safe names> <unsafe names>, the names as shell words.
set -euo pipefail

fail() { echo "FAILED: $*" >&2; exit 1; }

work=$(mktemp -d)
export HOME="$work" GIT_CONFIG_NOSYSTEM=1
REPO="$work/repo"
# shellcheck source=/dev/null
source "$1"
declare -a safe="($(<"$2"))" unsafe="($(<"$3"))"

git init --quiet --initial-branch=main "$REPO"
cd "$REPO"
git config user.name test
git config user.email test@example.org
commit() { git add --all && git commit --quiet --message change && git rev-parse HEAD; }

mkdir -p "$AGENT_SKILLS_DIR/one"
echo one >"$AGENT_SKILLS_DIR/one/SKILL.md"
echo protected >flake.nix
first=$(commit)

expect() { # free|protected what
  local rev paths
  rev=$(commit)
  mapfile -d '' paths < <(protected_changes "$first" "$rev")
  if [[ $1 == free ]]; then
    [[ $(protected_hash "$rev") == "$(protected_hash "$first")" ]] || fail "$2 needs approval"
    ((${#paths[@]} == 0)) || fail "$2 is listed as protected"
  else
    [[ $(protected_hash "$rev") != "$(protected_hash "$first")" ]] || fail "$2 needs no approval"
    ((${#paths[@]} > 0)) || fail "$2 is not listed as protected"
    # The summary for the owner must not break on the name.
    [[ -n $(git --literal-pathspecs diff --no-renames --stat "$first" "$rev" -- "${paths[@]}") ]] || fail "$2: empty summary"
  fi
  git reset --quiet --hard "$first"
}

for name in "${safe[@]}"; do
  is_agent_path "$AGENT_SKILLS_DIR/$name/$name.md" || fail "refused: $name"
done
for name in "${unsafe[@]}"; do
  if is_agent_path "$AGENT_SKILLS_DIR/$name/SKILL.md"; then fail "accepted folder: $name"; fi
  if is_agent_path "$AGENT_SKILLS_DIR/one/$name.md"; then fail "accepted file: $name"; fi
  # Git itself cannot hold these as a single name.
  [[ $name == "" || $name == . || $name == .. || $name == */* ]] && continue
  mkdir -p "$AGENT_SKILLS_DIR/$name"
  echo x >"$AGENT_SKILLS_DIR/$name/SKILL.md"
  expect protected "folder $name"
  echo x >"$AGENT_SKILLS_DIR/one/$name.md"
  expect protected "file $name"
done

mkdir "$AGENT_SKILLS_DIR/two" && echo two >"$AGENT_SKILLS_DIR/two/more.md" && echo more >>"$AGENT_SKILLS_DIR/one/SKILL.md"
expect free "a new and a changed skill"
rm "$AGENT_SKILLS_DIR/one/SKILL.md"
expect free "a removed skill"
ln -s /etc/shadow "$AGENT_SKILLS_DIR/one/link.md"
expect protected "a symbolic link"
chmod +x "$AGENT_SKILLS_DIR/one/SKILL.md"
expect protected "an executable file"
echo x >"$AGENT_SKILLS_DIR/one/default.nix"
expect protected "a Nix file"
echo x >"$AGENT_SKILLS_DIR/top.md"
expect protected "a file outside a skill folder"
git mv flake.nix "$AGENT_SKILLS_DIR/one/flake.md"
expect protected "a protected file moved to the skills"
echo "all agent file tests passed"
