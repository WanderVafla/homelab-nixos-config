# Second screen: shows the laptop's virtual monitor on the connected display. The laptop streams it
# with Sunshine over Tailscale; here Moonlight shows it.
# Pair once, while the laptop streams: sudo second-screen-pair
{ lib, pkgs, ... }:

let
  laptop = import ./laptop.nix;
  user = "second-screen";
  home = "/var/lib/second-screen";

  pair = pkgs.writeShellApplication {
    name = "second-screen-pair";
    runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.systemd pkgs.util-linux ];
    text = ''
      if [[ $EUID -ne 0 ]]; then
        echo "Run it with sudo." >&2
        exit 1
      fi
      # The viewer uses the same settings file.
      systemctl stop second-screen-watch second-screen.service
      trap 'systemctl start second-screen-watch' EXIT

      settings="${home}/.config/Moonlight Game Streaming Project/Moonlight.conf"
      rm -f "$settings"
      pin=$(shuf -i 1000-9999 -n 1)
      echo "On the laptop open https://localhost:47990/pin and enter PIN $pin (device name: homelab)"
      runuser -u ${user} -- env HOME=${home} QT_QPA_PLATFORM=offscreen SDL_VIDEODRIVER=dummy \
        timeout 120 ${lib.getExe pkgs.moonlight-qt} pair ${laptop.address} --pin "$pin" >/dev/null 2>&1 &

      # Moonlight does not exit after pairing, so wait for the laptop's certificate in its settings.
      while kill -0 $! 2>/dev/null; do
        if grep -qs 'srvcert=@ByteArray(-----BEGIN' "$settings"; then
          kill $!
          wait $! || true
          echo "Paired."
          exit 0
        fi
        sleep 1
      done
      echo "Not paired: is the second screen on (Super+D on the laptop)?" >&2
      exit 1
    '';
  };
in
lib.mkMerge [
  (import ./kiosk.nix { inherit lib pkgs; } {
    name = user;
    description = "Laptop's second screen on the connected display";
    vt = "7";
    runtimeInputs = [ pkgs.moonlight-qt ];
    environment.SDL_AUDIODRIVER = "dummy"; # no sound here, and no warning about it
    script = ''
      exec moonlight stream ${laptop.address} "Second screen" \
        --1080 --fps 60 --bitrate 20000 --packet-size 1024 \
        --video-codec HEVC --video-decoder hardware \
        --display-mode fullscreen --audio-on-host --quit-after
    '';
  })
  {
    environment.systemPackages = [ pair ];

    # One program at a time on the display; the browser is stopped before the picture appears.
    systemd.services.second-screen = {
      conflicts = [ "homelab-browser.service" ];
      after = [ "homelab-browser.service" ];
    };
  }
]
