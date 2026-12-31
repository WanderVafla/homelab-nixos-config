# The agent's access to the repository with the server configuration, in Forgejo on the host: git
# identity and credentials, the homelab-pr command, and read access to the deployer's clone.
{ config, lib, pkgs, ... }:

let
  cfg = config.homelab.repository;

  # Answers git's requests for a password with the token; "store" and "erase" are ignored.
  credentialHelper = pkgs.writeShellScript "homelab-git-credential" ''
    if [ "$1" = get ]; then
      printf 'username=hermes\npassword=%s\n' "$(${pkgs.coreutils}/bin/cat ${cfg.tokenFile})"
    fi
  '';

  homelab-pr = pkgs.writeShellApplication {
    name = "homelab-pr";
    runtimeInputs = with pkgs; [ coreutils curl git jq ];
    text = ''
      API="${cfg.serverUrl}/api/v1/repos/${cfg.fullName}"
      TOKEN_FILE="${cfg.tokenFile}"
    '' + builtins.readFile ./homelab-pr.sh;
  };
in
{
  # Set by the host (modules/base/hermes-container.nix).
  options.homelab.repository = {
    serverUrl = lib.mkOption {
      type = lib.types.str;
      description = "Forgejo as the container reaches it, without a slash at the end.";
    };
    fullName = lib.mkOption {
      type = lib.types.str;
      description = "The repository as owner/name.";
    };
    tokenFile = lib.mkOption {
      type = lib.types.str;
      description = "File with the token of the agent's Forgejo account.";
    };
  };

  config = {
    services.hermes-agent.extraPackages = [ homelab-pr ];

    programs.git = {
      enable = true;
      config = {
        user.name = "Hermes (homelab agent)";
        user.email = "hermes@homelab-server";
        init.defaultBranch = "main";
        credential.${cfg.serverUrl}.helper = "${credentialHelper}";
        # The deployer's clone is owned by root on the host and mounted read-only.
        safe.directory = "/var/lib/homelab-deploy/repo";
      };
    };
  };
}
