# Runs the fetch tests: `nix build .#checks.x86_64-linux.deploy-fetch`.
{ git, jq, python3, runCommand }:

runCommand "deploy-fetch-test" { nativeBuildInputs = [ git jq python3 ]; } ''
  bash ${./fetch.sh} ${../outage.sh} ${../fetch.sh} ${./silent_server.py}
  touch $out
''
