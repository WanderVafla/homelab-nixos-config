# Browser on the connected display, used from the laptop: Super+H there moves its mouse, keyboard and
# text clipboard here and back, the sound plays there, and the laptop sends its dark or light mode to
# `homelab-browser-theme` over SSH.
# The laptop side is home/modules/homelab-mouse in its own configuration.
# It starts in full screen: Ctrl+Tab switches pages, F11 shows or hides the tabs and the address bar.
# Ctrl+Alt+F1 on the server's own keyboard opens the login console.
{ config, lib, pkgs, ... }:

let
  pages = [
    "http://homelab-server:3000/d/homelab-wall?kiosk" # Grafana, without its menus
    "http://homelab-server:8080" # notes graph
  ];

  # "dark" or "light". Written by the owner's account, read by the browser's.
  themeFile = "/var/lib/homelab-browser-theme";
  owner = config.users.users.WanderVafla;

  # Lets the laptop's mouse and keyboard (Super+H there) control the display. Port 4242 is open only on
  # the tailnet, and only the laptop's certificate is accepted.
  mouseConfig = (pkgs.formats.toml { }).generate "lan-mouse.toml" {
    emulation_backend = "wlroots";
    # Cage has no layer shell, so this turns capture off: input only comes in.
    capture_backend = "layer-shell";
    authorized_fingerprints.${(import ../laptop.nix).mouseFingerprint} = "laptop";
  };

  themePortal = pkgs.python3.withPackages (python: [ python.dbus-next ]);

  theme = pkgs.writeShellApplication {
    name = "homelab-browser-theme";
    text = ''
      # Reads the mode from standard input.
      IFS= read -r mode
      case $mode in
        dark | light) echo "$mode" >${themeFile} ;;
        *)
          echo "Not a mode: use dark or light." >&2
          exit 2
          ;;
      esac
    '';
  };
in
lib.mkMerge [
  (import ./clipboard.nix { inherit config lib pkgs; })
  (import ./sound.nix { inherit lib; })
  (import ../kiosk.nix { inherit lib pkgs; } {
    name = "homelab-browser";
    description = "Browser on the connected display";
    vt = "8";
    cage = pkgs.callPackage ../cage { };
    cageArgs = [ "-s" ]; # allow switching to the login console
    # Not `path` of the service: the login session replaces PATH.
    runtimeInputs = [
      pkgs.chromium
      pkgs.coreutils # wl-copy runs cat
      pkgs.lan-mouse
      pkgs.socat
      pkgs.systemd
      pkgs.wl-clipboard
    ];
    # The laptop's layouts, in the same order: it sends the number of the active one.
    environment = {
      XKB_DEFAULT_LAYOUT = "us,ru,ch";
      XKB_DEFAULT_VARIANT = ",,fr";
    };
    script = ''
      # The bus of the user manager; Chromium and the portal must use the same one.
      export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
      ${lib.getExe themePortal} ${./theme_portal.py} ${themeFile} &
      lan-mouse --config ${mouseConfig} --cert-path /var/lib/homelab-browser/lan-mouse.pem daemon &
      ${builtins.readFile ./clipboard.sh}
      # The sockets that start PipeWire; a session older than sound.nix does not have them yet.
      systemctl --user start pipewire.socket pipewire-pulse.socket || true

      exec chromium --ozone-platform=wayland --start-fullscreen --no-first-run \
        --hide-crash-restore-bubble --password-store=basic \
        --user-data-dir=/var/lib/homelab-browser/profile \
        ${lib.escapeShellArgs pages}
    '';
  })
  {
    environment.systemPackages = [ theme ];
    systemd.tmpfiles.settings.homelab-browser-theme.${themeFile}.f = {
      user = owner.name;
      group = owner.group;
      mode = "0644";
      argument = "dark";
    };
  }
]
