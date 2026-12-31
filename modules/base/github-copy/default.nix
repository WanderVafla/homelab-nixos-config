# Copies the configuration to GitHub, as a backup outside the house: main there is the commit that
# runs on this server, not one that waits for approval or was rejected. It is never forced, so nothing
# here can delete what GitHub already has.
#
# The key is made on this server and never leaves it. Its public half must be registered once as a
# deploy key with write access: cat /var/lib/homelab-github-copy/key.pub
{ config, lib, pkgs, ... }:

let
  stateDir = "/var/lib/homelab-github-copy";

  github-copy = pkgs.writeShellApplication {
    name = "homelab-github-copy";
    runtimeInputs = with pkgs; [ coreutils git jq openssh ];
    text = ''
      TARGET="git@github.com:WanderVafla/homelab-nixos-config.git"
      REPO="/var/lib/homelab-deploy/repo"
      DEPLOYED_FILE="/var/lib/homelab-deploy/deployed-rev"
      KEY_COMMENT="${config.networking.hostName} github-copy"
      ERROR_FILE="${config.homelab.githubCopyErrorFile}"
      PUSH_TIMEOUT=300
    '' + builtins.readFile ../deploy/outage.sh + builtins.readFile ./github-copy.sh;
  };
in
{
  options.homelab.githubCopyErrorFile = lib.mkOption {
    type = lib.types.str;
    readOnly = true;
    default = "${stateDir}/error.json";
    description = "Exists while the copy on GitHub does not work; the approval bot reports it.";
  };

  config = {
    # From https://api.github.com/meta
    programs.ssh.knownHosts."github.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";

    users.users.github-copy = {
      isSystemUser = true;
      group = "github-copy";
    };
    users.groups.github-copy = { };

    systemd.services.homelab-github-copy = {
      description = "Copy the configuration to GitHub";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment.HOME = stateDir;
      # Many starts in a row must not leave a failed unit, which would roll back a deploy.
      startLimitIntervalSec = 0;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe github-copy;
        User = "github-copy";
        Group = "github-copy";
        StateDirectory = "homelab-github-copy";
        StateDirectoryMode = "0755"; # the public key and the error are for everyone
        UMask = "0022"; # ssh-keygen makes the private key readable for this user only
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
    };

    systemd.timers.homelab-github-copy = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnActiveSec = "1min";
        OnUnitInactiveSec = "15min";
      };
    };
  };
}
