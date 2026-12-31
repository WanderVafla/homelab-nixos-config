# Forgejo: git server with the owner's projects, some of which live only here, and the source of this
# server's configuration (../../base/deploy).
#
# The laptop pushes over SSH (port 2222, Forgejo's own SSH server, separate from the host's sshd).
# A repository is created, private, by the first push to it. Web interface: port 3001.
# Reachable only over Tailscale: the LAN firewall keeps both ports closed and tailscale0 is a
# trusted interface.
{ config, ... }:

let
  httpPort = 3001; # 3000 is Grafana
  sshPort = 2222;
in
{
  imports = [ ./owner-account.nix ./hermes-access.nix ./update-copy.nix ];

  services.forgejo = {
    enable = true;
    settings = {
      server = {
        DOMAIN = config.networking.hostName;
        HTTP_PORT = httpPort;
        START_SSH_SERVER = true;
        BUILTIN_SSH_SERVER_USER = "git";
        SSH_USER = "git";
        SSH_PORT = sshPort;
        SSH_LISTEN_PORT = sshPort;
      };
      service = {
        DISABLE_REGISTRATION = true;
        REQUIRE_SIGNIN_VIEW = true;
      };
      repository = {
        ENABLE_PUSH_CREATE_USER = true;
        DEFAULT_PUSH_CREATE_PRIVATE = true;
        DEFAULT_PRIVATE = "private";
      };
      # Copied projects bring their GitHub workflows along; they must not run here.
      actions.ENABLED = false;
    };
  };
}
