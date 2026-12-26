# `homelab-browser-clipboard copy|paste`: write or read the text clipboard of the browser's session. The
# laptop calls it over SSH when its keyboard moves to the display and back.
{ config, lib, pkgs, ... }:

let
  directory = "/run/homelab-browser";
in
{
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "homelab-browser-clipboard";
      runtimeInputs = [ pkgs.socat ];
      text = ''
        case "''${1-}" in
          copy) exec socat -u STDIN UNIX-CONNECT:${directory}/copy ;;
          paste) exec socat -u UNIX-CONNECT:${directory}/paste STDOUT ;;
          *)
            echo "Use copy or paste." >&2
            exit 2
            ;;
        esac
      '';
    })
  ];

  # Only this group reaches the clipboard; its content stays in memory.
  users.users.WanderVafla.extraGroups = [ config.users.groups.homelab-browser.name ];
  systemd.services.homelab-browser.serviceConfig = {
    RuntimeDirectory = baseNameOf directory;
    RuntimeDirectoryMode = "0750";
  };
}
