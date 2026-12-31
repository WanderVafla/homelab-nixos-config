# Runs the bot against a fake Telegram: `nix build .#checks.x86_64-linux.approval-bot`.
{ jq, runCommand, writeShellScriptBin }:

let
  fakeCurl = writeShellScriptBin "curl" (builtins.readFile ./fake-curl.sh);
in
runCommand "approval-bot-test" { nativeBuildInputs = [ fakeCurl jq ]; } ''
  bash ${./messages.sh} ${../skill-watch.sh} ${../approval-bot.sh}
  bash ${./skill-message.sh} ${../skill-watch.sh}
  touch $out
''
