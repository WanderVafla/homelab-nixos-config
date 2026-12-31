# Pull deployer: every 5 minutes applies the newest commit of main with health checks and rollback.
{ config, lib, pkgs, ... }@args:

let
  stateDir = "/var/lib/homelab-deploy";
  triggerDir = "/var/lib/homelab-deploy-trigger";

  # Units that must be active after a deploy, in addition to the built-in checks.
  healthUnits = lib.optional (config.containers ? hermes) "container@hermes.service";

  homelab-deploy = pkgs.writeShellApplication {
    name = "homelab-deploy";
    runtimeInputs = with pkgs; [
      coreutils
      git
      gnugrep
      iproute2
      jq
      nix
      systemd
      tailscale
      util-linux
    ];
    text = ''
      REMOTE="file://${config.homelab.repository.path}"
      UPLOAD_PACK="${import ./upload-pack.nix args}"
      WEB_URL="${config.homelab.repository.webUrl}"
      BRANCH="main"
      HOST="homelab-server"
      ADMIN_USER="WanderVafla"
      STATE_DIR="${stateDir}"
      FETCH_TIMEOUT=300
      HEALTH_TIMEOUT=120
      HEALTH_UNITS="${lib.concatStringsSep " " healthUnits}"
    '' + lib.concatMapStrings builtins.readFile [
      ./agent-files.sh
      ./outage.sh
      ./fetch.sh
      ./homelab-deploy.sh
    ];
  };
in
{
  imports = [ ./repository.nix ./status.nix ];

  options.homelab.deploy.package = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    default = homelab-deploy;
    description = "The homelab-deploy command, for other modules that call it.";
  };

  config = {
    environment.systemPackages = [ homelab-deploy ];

    # Readable by everyone: status and revisions are not secret, and the hermes container reads them.
    systemd.tmpfiles.rules = [ "d ${stateDir} 0755 root root -" ];

    systemd.services.homelab-deploy = {
      description = "Pull and apply homelab-nixos-config with rollback";
      # The build downloads from the binary cache.
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      # Many triggers in a row must not make systemd refuse the next start, for example an approval.
      startLimitIntervalSec = 0;
      # Never restart this unit during its own switch-to-configuration run.
      restartIfChanged = false;
      environment.HOME = "/root";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${homelab-deploy}/bin/homelab-deploy run";
      };
    };

    # Run a deploy as soon as something changes in the trigger directory. The container owns its
    # content, so the host reacts only to the change and never reads or deletes anything there.
    # PathChanged, unlike PathExistsGlob, does not start the service again for what is left there.
    systemd.paths.homelab-deploy-trigger = {
      wantedBy = [ "paths.target" ];
      pathConfig = {
        PathChanged = triggerDir;
        Unit = "homelab-deploy.service";
      };
    };

    systemd.timers.homelab-deploy = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "3min";
        OnUnitInactiveSec = "5min";
      };
    };
  };
}
