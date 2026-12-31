# Nix daemon: flakes, store optimisation, garbage collection and who the daemon trusts.
{ lib, ... }:

{
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    auto-optimise-store = true;

    # Nobody, not even root, gets extra rights through the daemon. Its socket is mounted into the
    # hermes container, where root has the same uid as here, and a trusted user of the daemon is as
    # good as root on the host. Root on the host does not need this: it uses the store directly.
    trusted-users = lib.mkForce [ ];
  };

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
}
