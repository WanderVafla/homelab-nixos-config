# Builds the configuration of one full-screen program on the connected display: a system user, a
# login session and a service that runs the program in Cage on its own virtual terminal.
# watch.nix starts and stops the service.
{ lib, pkgs }:

{
  name,
  description,
  vt,
  # Shell commands; the last one runs the program.
  script,
  runtimeInputs,
  environment ? { },
  cage ? pkgs.cage,
  cageArgs ? [ ],
}:

let
  home = "/var/lib/${name}";
  chvt = lib.getExe' pkgs.kbd "chvt";

  program = pkgs.writeShellApplication {
    name = "${name}-viewer";
    runtimeInputs = [ pkgs.wlr-randr ] ++ runtimeInputs;
    text = ''
      # Only the external display: Cage would otherwise use the server's own panel too.
      wlr-randr --output eDP-1 --off || true
      ${script}
    '';
  };
in
{
  users.users.${name} = {
    isSystemUser = true;
    group = name;
    inherit home;
    createHome = true;
    # Keep a full user manager (and its D-Bus bus) running. The program's session alone creates
    # /run/user/<uid> without a bus; switch-to-configuration then fails to reload this user's
    # units, and the deployer rolls back every deploy made while the program runs.
    linger = true;
  };
  users.groups.${name} = { };

  hardware.graphics = {
    enable = true;
    extraPackages = [ pkgs.intel-media-driver ]; # hardware video decoding
  };

  # Gives the program a login session, which is what lets it use the display without root.
  security.pam.services.${name}.startSession = true;

  systemd.services.${name} = {
    inherit description;
    after = [ "systemd-user-sessions.service" "systemd-logind.service" ];
    # A new version is picked up at the next start, without cutting the picture.
    restartIfChanged = false;
    environment = {
      HOME = home;
      LIBVA_DRIVER_NAME = "iHD";
    } // environment;
    serviceConfig = {
      User = name;
      PAMName = name;
      TTYPath = "/dev/tty${vt}";
      TTYReset = true;
      TTYVHangup = true;
      TTYVTDisallocate = true;
      StandardInput = "tty-fail";
      StandardOutput = "journal";
      StandardError = "journal";
      ExecStartPre = "+${chvt} ${vt}";
      # "-": a program that exits is normal here, and a failed unit would make homelab-deploy
      # roll back.
      ExecStart = "-${lib.getExe cage} ${lib.escapeShellArgs cageArgs} -- ${lib.getExe program}";
      ExecStopPost = "+-${chvt} 1";
      TimeoutStopSec = 10;
    };
  };
}
