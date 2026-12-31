# Which files of the repository the agent may change without the owner's approval: its own skills,
# <directory>/<skill>/<file>.md. Everything else is protected. Text cannot run code; any Nix file,
# even one inside the container config, can run code as root in the container and read the secrets
# mounted there.
#
# Names count too: they end up in scripts that run as root in the container. So a name with any
# unusual character is protected, and so is everything but a plain file, such as a symbolic link.
# modules/hermes/skill-name.nix accepts the same names.
#
# REPO, the clone, is set by the script that uses this.

AGENT_SKILLS_DIR=modules/hermes/agent-skills

is_agent_path() { # path
  local LC_ALL=C name='[A-Za-z0-9_][A-Za-z0-9._-]*'
  [[ $1 =~ ^$AGENT_SKILLS_DIR/$name/$name\.md$ ]]
}

is_agent_file() { # mode path
  [[ $1 == 100644 ]] && is_agent_path "$2"
}

# Hash of all protected files at a commit. Fails loudly if the commit cannot be listed.
protected_hash() { # rev
  local listing mode type object path
  # Quoted paths: an unusual name stays on one line and never matches is_agent_path.
  listing=$(git -C "$REPO" -c core.quotePath=true ls-tree -r --full-tree "$1") || return 1
  [[ -n $listing ]] || return 1
  while IFS=$'\t' read -r meta path; do
    read -r mode type object <<<"$meta"
    if ! is_agent_file "$mode" "$path"; then
      printf '%s %s %s\t%s\n' "$mode" "$type" "$object" "$path"
    fi
  done <<<"$listing" | sha256sum | cut -d' ' -f1
}

# Print the protected files that differ between two commits, each ended by a NUL byte.
protected_changes() { # base rev
  local old_mode new_mode path mode
  while read -r -d '' old_mode new_mode _ && IFS= read -r -d '' path; do
    for mode in "${old_mode#:}" "$new_mode"; do
      # 000000: the file does not exist on this side.
      if [[ $mode != 000000 ]] && ! is_agent_file "$mode" "$path"; then
        printf '%s\0' "$path"
        break
      fi
    done
  done < <(git -c safe.directory="$REPO" -C "$REPO" diff --raw -z --no-renames "$1" "$2")
}
