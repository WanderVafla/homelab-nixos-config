# Host name and network management.
{ ... }:

{
  networking.hostName = "homelab-server";
  networking.networkmanager = {
    enable = true;
    # Sleeping between packets delays some of them by up to 0.1 s, which makes the mouse of
    # services/display jerk.
    wifi.powersave = false;
  };
}
