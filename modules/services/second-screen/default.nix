# Second screen: shows the laptop's virtual monitor on the display connected to this server.
# The laptop streams it with Sunshine over Tailscale; here Moonlight runs full screen in Cage, on
# its own virtual terminal. Pair once, while the laptop streams: sudo second-screen-pair
{ lib, pkgs, ... }:

let
  laptop = "100.84.135.8"; # tailnet address
  sunshinePort = 47989;
  user = "second-screen";
  home = "/var/lib/second-screen";
  viewerUnit = "second-screen.service";
  vt = "7";

  viewer = pkgs.writeShellApplication {
    name = "second-screen-viewer";
    runtimeInputs = [ pkgs.wlr-randr pkgs.moonlight-qt ];
    text = ''
      # Only the external display: Cage would otherwise use the server's own panel too.
      wlr-randr --output eDP-1 --off || true
      exec moonlight stream ${laptop} "Second screen" \
        --1080 --fps 60 --bitrate 20000 --packet-size 1024 \
        --video-codec HEVC --video-decoder hardware \
        --display-mode fullscreen --audio-on-host --quit-after
    '';
  };

  watch = pkgs.writeShellApplication {
    name = "second-screen-watch";
    runtimeInputs = [ pkgs.bash pkgs.coreutils pkgs.systemd ];
    text = ''
      LAPTOP=${laptop}
      PORT=${toString sunshinePort}
      VIEWER_UNIT=${viewerUnit}
      ${builtins.readFile ./watch.sh}
    '';
  };

  pair = pkgs.writeShellApplication {
    name = "second-screen-pair";
    runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.systemd pkgs.util-linux ];
    text = ''
      if [[ $EUID -ne 0 ]]; then
        echo "Run it with sudo." >&2
        exit 1
      fi
      # The viewer uses the same settings file.
      systemctl stop second-screen-watch ${viewerUnit}
      trap 'systemctl start second-screen-watch' EXIT

      settings="${home}/.config/Moonlight Game Streaming Project/Moonlight.conf"
      rm -f "$settings"
      pin=$(shuf -i 1000-9999 -n 1)
      echo "On the laptop open https://localhost:47990/pin and enter PIN $pin (device name: homelab)"
      runuser -u ${user} -- env HOME=${home} QT_QPA_PLATFORM=offscreen SDL_VIDEODRIVER=dummy \
        timeout 120 ${lib.getExe pkgs.moonlight-qt} pair ${laptop} --pin "$pin" >/dev/null 2>&1 &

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
{
  users.users.${user} = {
    isSystemUser = true;
    group = user;
    inherit home;
    createHome = true;
    # Keep a full user manager (and its D-Bus bus) running. The viewer's session alone creates
    # /run/user/<uid> without a bus; switch-to-configuration then fails to reload this user's
    # units, and the deployer rolls back every deploy made while the second screen is on.
    linger = true;
  };
  users.groups.${user} = { };

  environment.systemPackages = [ pair ];

  hardware.graphics = {
    enable = true;
    extraPackages = [ pkgs.intel-media-driver ]; # hardware video decoding
  };

  # Gives the viewer a login session, which is what lets it use the display without root.
  security.pam.services.second-screen.startSession = true;

  systemd.services.second-screen = {
    description = "Laptop's second screen on the connected display";
    after = [ "systemd-user-sessions.service" "systemd-logind.service" ];
    # A new version is picked up at the next connection, without cutting the picture.
    restartIfChanged = false;
    environment = {
      HOME = home;
      SDL_AUDIODRIVER = "dummy"; # no sound here, and no warning about it
      LIBVA_DRIVER_NAME = "iHD";
    };
    serviceConfig = {
      User = user;
      PAMName = "second-screen";
      TTYPath = "/dev/tty${vt}";
      TTYReset = true;
      TTYVHangup = true;
      TTYVTDisallocate = true;
      StandardInput = "tty-fail";
      StandardOutput = "journal";
      StandardError = "journal";
      ExecStartPre = "+${lib.getExe' pkgs.kbd "chvt"} ${vt}";
      # "-": a lost stream is normal here, and a failed unit would make homelab-deploy roll back.
      ExecStart = "-${lib.getExe pkgs.cage} -- ${lib.getExe viewer}";
      ExecStopPost = "+-${lib.getExe' pkgs.kbd "chvt"} 1";
      TimeoutStopSec = 10;
    };
  };

  systemd.services.second-screen-watch = {
    description = "Show the laptop's second screen while the laptop streams it";
    wantedBy = [ "multi-user.target" ];
    after = [ "tailscaled.service" ];
    serviceConfig = {
      ExecStart = lib.getExe watch;
      Restart = "always";
      RestartSec = 5;
    };
  };
}
