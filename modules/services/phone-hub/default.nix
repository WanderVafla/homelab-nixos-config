# Notification hub for the owner's phone and laptop: messages wait here while a device is offline.
#
# ntfy keeps each message for 3 days in a topic per receiver ("phone", "laptop"), and the ringer
# (./ringer) posts it to the device at once, again later if the device is offline, and writes the
# permanent archive. Devices fetch what they missed from ntfy on their own when they are back online;
# they never subscribe, because an open connection would cost the phone's battery.
#
# Reachable only over Tailscale: the LAN firewall keeps the port closed and tailscale0 is a trusted
# interface. Every topic needs a token.
{ config, lib, pkgs, ... }:

let
  port = 2586;
  ringer = pkgs.callPackage ./package.nix { };
in
{
  # NTFY_AUTH_USERS, NTFY_AUTH_ACCESS, NTFY_AUTH_TOKENS: a user per device and one for the ringer.
  # A device reads only its own topic and writes only to the others.
  age.secrets.phone-hub-ntfy.file = ../../../secrets/phone-hub-ntfy.age;
  # NTFY_TOKEN, and <PHONE|LAPTOP>_ADDRESS and _RING_TOKEN of the devices.
  age.secrets.phone-hub-ringer.file = ../../../secrets/phone-hub-ringer.age;

  services.ntfy-sh = {
    enable = true;
    environmentFile = config.age.secrets.phone-hub-ntfy.path;
    settings = {
      base-url = "http://${config.networking.hostName}:${toString port}";
      listen-http = ":${toString port}";
      auth-default-access = "deny-all";
      cache-duration = "72h";
      # The default of 4 KB is less than the longest notification.
      message-size-limit = "64k";
      # Without this a longer message would silently become a file instead of being refused.
      attachment-cache-dir = "";
      web-root = "disable";
      # A device that was offline sends everything at once; the default limit is 60 requests.
      visitor-request-limit-exempt-hosts = "127.0.0.1,::1,100.64.0.0/10";
    };
  };

  systemd.services = {
    ntfy-sh.restartTriggers = [ config.age.secrets.phone-hub-ntfy.file ];

    phone-hub-ringer = {
      description = "Ring devices for messages in ntfy and archive them";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "ntfy-sh.service" ];
      restartTriggers = [ config.age.secrets.phone-hub-ringer.file ];
      environment = {
        NTFY_ADDRESS = "127.0.0.1:${toString port}";
        ARCHIVE = "/var/lib/phone-hub/archive.db";
      };
      serviceConfig = {
        ExecStart = lib.getExe ringer;
        EnvironmentFile = config.age.secrets.phone-hub-ringer.path;
        DynamicUser = true;
        StateDirectory = "phone-hub";
        # The archive holds the text of private notifications.
        StateDirectoryMode = "0700";
        UMask = "0077";
        Restart = "always";
        RestartSec = 10;
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
        CapabilityBoundingSet = "";
        SystemCallFilter = [ "@system-service" ];
      };
    };
  };
}
