# git-upload-pack for the repository on disk, run as Forgejo's user instead of root. Forgejo can
# write everything in that repository, including its git configuration: nothing in there may run
# as root or make git read files that only root may read.
{ config, pkgs, ... }:

let
  inherit (config.services.forgejo) user group;
in
pkgs.writeShellScript "forgejo-upload-pack" ''
  exec ${pkgs.coreutils}/bin/env --ignore-environment HOME=/var/empty \
    ${pkgs.util-linux}/bin/setpriv --reuid=${user} --regid=${group} --clear-groups --no-new-privs \
    ${pkgs.git}/bin/git-upload-pack "$@"
''
