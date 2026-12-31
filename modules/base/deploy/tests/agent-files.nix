# Runs the tests of agent-files.sh, and compares it with the names that the skill installer accepts:
# `nix build .#checks.x86_64-linux.agent-files`.
{ git, lib, runCommand }:

let
  isSafe = import ../../../hermes/skill-name.nix;
  safe = [ "a" "SKILL.md" "my-skill_2.0" "_x" "A" "a..b" ];
  unsafe = [ "" "." ".." ".hidden" "-rf" "a b" "a\nb" "a\tb" "a'b" "a\"b" "a;b" "a$(id)" "a`id`" "a/b" "a&b" "a|b" "a*" "a\\b" "é" "аgent" ];
in
assert lib.assertMsg (lib.all isSafe safe) "skill-name.nix refuses a safe name";
assert lib.assertMsg (!lib.any isSafe unsafe) "skill-name.nix accepts an unsafe name";
runCommand "agent-files-test" {
  nativeBuildInputs = [ git ];
  passAsFile = [ "safeNames" "unsafeNames" ];
  safeNames = lib.concatMapStrings (name: "${lib.escapeShellArg name}\n") safe;
  unsafeNames = lib.concatMapStrings (name: "${lib.escapeShellArg name}\n") unsafe;
} ''
  bash ${./agent-files.sh} ${../agent-files.sh} "$safeNamesPath" "$unsafeNamesPath"
  touch $out
''
