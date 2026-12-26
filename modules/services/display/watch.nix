# Decides what the connected display shows; see watch.sh.
{ lib, pkgs, ... }:

let
  laptop = import ./laptop.nix;

  watch = pkgs.writeShellApplication {
    name = "second-screen-watch";
    runtimeInputs = [ pkgs.bash pkgs.coreutils pkgs.systemd ];
    text = ''
      LAPTOP=${laptop.address}
      PORT=${toString laptop.port}
      VIEWER_UNIT=second-screen.service
      IDLE_UNIT=homelab-browser.service
      ${builtins.readFile ./watch.sh}
    '';
  };
in
{
  systemd.services.second-screen-watch = {
    description = "Show the laptop's second screen while the laptop streams it, else the browser";
    wantedBy = [ "multi-user.target" ];
    after = [ "tailscaled.service" ];
    serviceConfig = {
      ExecStart = lib.getExe watch;
      Restart = "always";
      RestartSec = 5;
    };
  };
}
