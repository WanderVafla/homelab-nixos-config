# Notification hub for the owner's phone and laptop: messages wait here while a device is offline.
#
# Both devices write to the topic "incoming". The ringer (./ringer) writes the permanent archive,
# decides which device shows a message, puts it into the device's inbox (the topics "phone" and
# "laptop", kept for 3 days) and posts it to the device at once, again later if it is offline. Devices fetch what they missed from ntfy on their own when they are back online;
# they never subscribe, because an open connection would cost the phone's battery.
#
# Reachable only over Tailscale: the LAN firewall keeps the port closed and tailscale0 is a trusted
# interface. Every topic needs a token.
{ config, lib, pkgs, ... }:

let
  port = 2586;
  ringer = pkgs.callPackage ./package.nix { };
  cfg = config.services.phone-notify-hub;
in
{
  options.services.phone-notify-hub.routing = {
    mode = lib.mkOption {
      type = lib.types.enum [ "where-i-am" "everywhere" "archive-only" ];
      default = "where-i-am";
      description = "Which devices show notifications, until the owner chooses another mode on a device.";
    };
    followWindow = lib.mkOption {
      type = lib.types.strMatching "0|[0-9]+[smh]";
      default = "15m";
      description = "How old a notice may be that moves to the phone when the owner leaves the laptop; 0 turns this off.";
    };
  };

  # NTFY_AUTH_USERS and NTFY_AUTH_TOKENS: a user per device and one for the ringer.
  config.age.secrets.phone-hub-ntfy.file = ../../../secrets/phone-hub-ntfy.age;
  # NTFY_TOKEN, and <PHONE|LAPTOP>_ADDRESS and _RING_TOKEN of the devices.
  config.age.secrets.phone-hub-ringer.file = ../../../secrets/phone-hub-ringer.age;

  config.services.ntfy-sh = {
    enable = true;
    environmentFile = config.age.secrets.phone-hub-ntfy.path;
    settings = {
      base-url = "http://${config.networking.hostName}:${toString port}";
      listen-http = ":${toString port}";
      auth-default-access = "deny-all";
      # A device reads only its own inbox and writes only to the ringer.
      auth-access = [
        "phone:incoming:write-only"
        "phone:phone:read-only"
        "laptop:incoming:write-only"
        "laptop:laptop:read-only"
        "ringer:incoming:read-only"
        "ringer:phone:write-only"
        "ringer:laptop:write-only"
      ];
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

  config.systemd.services = {
    ntfy-sh.restartTriggers = [ config.age.secrets.phone-hub-ntfy.file ];

    phone-hub-ringer = {
      description = "Ring devices for messages in ntfy and archive them";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "ntfy-sh.service" ];
      restartTriggers = [ config.age.secrets.phone-hub-ringer.file ];
      environment = {
        NTFY_ADDRESS = "127.0.0.1:${toString port}";
        ARCHIVE = "/var/lib/phone-hub/archive.db";
        ROUTING_MODE = cfg.routing.mode;
        FOLLOW_WINDOW = cfg.routing.followWindow;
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
