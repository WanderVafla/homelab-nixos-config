# Sound of the browser on the laptop. PipeWire sends it to port 4713 on this server's localhost, which
# the laptop forwards to its own sound server over SSH while it is on
# (home/modules/homelab-mouse/sound.nix in its configuration).
{ lib, ... }:

{
  security.rtkit.enable = true;

  services.pipewire = {
    enable = true;
    pulse.enable = true;

    extraConfig.pipewire."60-laptop-sound"."context.modules" = [
      {
        name = "libpipewire-module-pulse-tunnel";
        args = {
          "tunnel.mode" = "sink";
          "pulse.server.address" = "tcp:127.0.0.1:4713";
          # Total delay, kept constant and reported to the browser, which holds the picture back by
          # as much. It must be longer than the laptop's own delay: up to 500 ms when the laptop
          # plays through the phone.
          "pulse.latency" = 700;
          "reconnect.interval.ms" = 5000;
          "stream.props" = {
            "node.name" = "laptop";
            "node.description" = "Laptop";
          };
        };
      }
    ];

    # Only the laptop plays sound, never the server's own speaker or the monitor.
    wireplumber.extraConfig."60-no-devices"."wireplumber.profiles".main = {
      "monitor.alsa" = "disabled";
      "monitor.bluez" = "disabled";
    };
  };

  # Notice within a minute that the laptop went to sleep. Otherwise its old SSH session keeps port
  # 4713 for hours, and the sound does not come back.
  services.openssh.settings = {
    ClientAliveInterval = lib.mkDefault 15;
    ClientAliveCountMax = lib.mkDefault 4;
  };
}
