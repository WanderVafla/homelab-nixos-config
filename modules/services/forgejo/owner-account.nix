# The owner's Forgejo account, created once: administrator, with the SSH keys of the login account.
# Read the first password with: sudo cat /var/lib/forgejo-owner/password
# Afterwards the account is managed in the web interface; this never touches it again.
{ config, lib, pkgs, ... }:

let
  forgejo = config.services.forgejo;
  stateDir = "/var/lib/forgejo-owner";

  createOwner = pkgs.writeShellApplication {
    name = "forgejo-create-owner";
    runtimeInputs = [ forgejo.package pkgs.coreutils pkgs.curl pkgs.gnugrep pkgs.jq ];
    text = builtins.readFile ./create-owner.sh;
  };
in
{
  systemd.services.forgejo-owner = {
    description = "Create the owner's Forgejo account";
    wantedBy = [ "multi-user.target" ];
    requires = [ "forgejo.service" ];
    after = [ "forgejo.service" ];
    unitConfig.ConditionPathExists = "!${stateDir}/done";
    environment = {
      OWNER = "vladyslav";
      EMAIL = "vladyslav@${config.networking.hostName}";
      KEYS_FILE = pkgs.writeText "forgejo-owner-keys"
        (lib.concatLines config.users.users.WanderVafla.openssh.authorizedKeys.keys);
      API = "http://127.0.0.1:${toString forgejo.settings.server.HTTP_PORT}/api/v1";
      FORGEJO_WORK_DIR = forgejo.stateDir;
      FORGEJO_CUSTOM = forgejo.customDir;
    };
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe createOwner;
      User = forgejo.user;
      Group = forgejo.group;
      StateDirectory = "forgejo-owner";
      StateDirectoryMode = "0700";
      UMask = "0077";
    };
  };
}
