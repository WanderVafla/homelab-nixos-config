# What the Hermes agent may do in Forgejo: its own account may push branches and open pull requests
# in the repository of this configuration. On main it may push only commits that touch nothing but
# its Markdown skills; the owner pushes and merges everything else.
#
# Applied again at every activation, at boot and every hour, so a change made in the web interface
# does not last.
{ config, lib, pkgs, ... }:

let
  forgejo = config.services.forgejo;
  repository = config.homelab.repository;
  hermes = config.containers.hermes.config.users;

  grantAccess = pkgs.writeShellApplication {
    name = "forgejo-hermes-access";
    runtimeInputs = [ forgejo.package pkgs.coreutils pkgs.curl pkgs.gawk pkgs.jq ];
    text = builtins.readFile ./hermes-access.sh;
  };

  reportAccess = pkgs.writeShellApplication {
    name = "forgejo-report-access";
    runtimeInputs = [ grantAccess pkgs.coreutils pkgs.jq ];
    text = ''
      ERROR_FILE="${config.homelab.hermesAccessErrorFile}"
    '' + builtins.readFile ../../base/deploy/outage.sh + builtins.readFile ./report-access.sh;
  };
in
{
  options.homelab.hermesForgejoTokenDir = lib.mkOption {
    type = lib.types.str;
    readOnly = true;
    default = "/var/lib/forgejo-hermes";
    description = "Directory with the file \"token\" of the agent's Forgejo account, for its container.";
  };

  options.homelab.hermesAccessErrorFile = lib.mkOption {
    type = lib.types.str;
    readOnly = true;
    default = "/var/lib/forgejo-owner/hermes-access-error.json";
    description = "Exists while the rights could not be applied; the approval bot reports it.";
  };

  config = {
    # Forgejo decides with `git diff --name-only` which files a push to main touches. With rename
    # detection that lists only the new name, so moving a protected file into the skills directory
    # would pass. Merges keep their own rename detection.
    services.forgejo.settings."git.config" = {
      "diff.renames" = false;
      "merge.renames" = true;
    };

    # Forgejo writes the token; the setgid bit gives it the group of the agent, which reads it.
    systemd.tmpfiles.rules = [
      "d ${config.homelab.hermesForgejoTokenDir} 2750 ${forgejo.user} ${toString hermes.groups.hermes.gid} -"
    ];

    systemd.services.forgejo-hermes-access = {
      description = "Give the Hermes agent its rights in Forgejo";
      wantedBy = [ "multi-user.target" ];
      requires = [ "forgejo.service" ];
      after = [ "forgejo.service" "forgejo-owner.service" ];
      # Many starts in a row must not leave a failed unit, which would roll back a deploy.
      startLimitIntervalSec = 0;
      environment = {
        OWNER = repository.owner;
        REPOSITORY = repository.name;
        AGENT = "hermes";
        AGENT_EMAIL = "hermes@${config.networking.hostName}";
        AGENT_TOKEN_FILE = "${config.homelab.hermesForgejoTokenDir}/token";
        # Like is_agent_path in modules/base/deploy/agent-files.sh, which also checks the characters
        # of the names and the file type: what passes only here waits for the owner's approval.
        AGENT_FILES = "modules/hermes/agent-skills/*/*.md";
        API = "http://127.0.0.1:${toString forgejo.settings.server.HTTP_PORT}/api/v1";
        FORGEJO_WORK_DIR = forgejo.stateDir;
        FORGEJO_CUSTOM = forgejo.customDir;
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe reportAccess;
        User = forgejo.user;
        Group = forgejo.group;
        StateDirectory = "forgejo-owner"; # the owner's token
        StateDirectoryMode = "0700";
        UMask = "0027";
      };
    };

    systemd.timers.forgejo-hermes-access = {
      wantedBy = [ "timers.target" ];
      timerConfig.OnUnitInactiveSec = "1h";
    };

    # The container reaches Forgejo at the host's address; the LAN firewall keeps the port closed.
    networking.firewall.interfaces."ve-hermes".allowedTCPPorts = [ forgejo.settings.server.HTTP_PORT ];
  };
}
