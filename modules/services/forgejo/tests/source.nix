# The way of a commit from Forgejo to the deployer and to GitHub, and what the agent may do on it.
# The machine has Forgejo, the deployer, the copy to GitHub and a container with the agent's tools;
# its own SSH server plays GitHub. The deployer cannot build here (no network), so the test follows
# it up to the approval.
# Not part of `nix flake check`; run it with `nix build .#forgejo-source-test`.
{ pkgs, testers }:

let
  keys = import "${pkgs.path}/nixos/tests/ssh-keys.nix" pkgs;
in
testers.runNixOSTest {
  name = "forgejo-source";

  nodes.server = { config, lib, pkgs, ... }: {
    imports = [
      ../default.nix
      ../../../base/deploy
      ../../../base/github-copy
    ];

    networking.hostName = lib.mkForce "homelab-server";
    virtualisation.memorySize = 2048;
    environment.systemPackages = [ config.services.forgejo.package pkgs.git pkgs.jq pkgs.sqlite ];
    # Only the test starts these.
    systemd.timers.homelab-deploy.enable = false;
    systemd.timers.homelab-github-copy.enable = false;
    systemd.tmpfiles.rules = [ "d /var/lib/homelab-deploy-trigger 0755 root root -" ];

    users.users.WanderVafla = {
      isNormalUser = true;
      openssh.authorizedKeys.keys = [ keys.snakeOilPublicKey ];
    };

    # GitHub.
    networking.hosts."127.0.0.1" = [ "github.com" ];
    services.openssh.enable = true;
    environment.etc."ssh/test_host_key" = { source = keys.snakeOilEd25519PrivateKey; mode = "0400"; };
    services.openssh.hostKeys = [{ type = "ed25519"; path = "/etc/ssh/test_host_key"; }];
    users.users.git = { isNormalUser = true; };
    specialisation.known.configuration.programs.ssh.knownHosts."github.com".publicKey =
      lib.mkForce keys.snakeOilEd25519PublicKey;

    # The same program under another version, as after an update.
    specialisation.updated.configuration.services.forgejo.package =
      lib.mkForce (pkgs.forgejo-lts // { version = "99.0.0"; });

    containers.hermes = {
      autoStart = true;
      privateNetwork = true;
      hostAddress = "10.231.0.1";
      localAddress = "10.231.0.2";
      bindMounts."/run/secrets/forgejo".hostPath = config.homelab.hermesForgejoTokenDir;
      config = { lib, ... }@agent: {
        imports = [ ../../../hermes/repository ];
        options.services.hermes-agent.extraPackages = lib.mkOption { type = lib.types.listOf lib.types.package; };
        config = {
          environment.systemPackages = agent.config.services.hermes-agent.extraPackages;
          homelab.repository = {
            serverUrl = "http://10.231.0.1:3001";
            fullName = "vladyslav/homelab-nixos-config";
            tokenFile = "/run/secrets/forgejo/token";
          };
          users.users.hermes = { isNormalUser = true; uid = 2000; group = "hermes"; };
          users.groups.hermes.gid = 2000;
          system.stateVersion = "26.05";
        };
      };
    };
  };

  testScript = ''
    owner_key = "${keys.snakeOilPrivateKey}"
  '' + builtins.readFile ./source.py;
}
