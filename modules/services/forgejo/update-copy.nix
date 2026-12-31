# Copies Forgejo's database before another version of Forgejo starts, and puts the copy back when the
# old version returns shortly afterwards, as in a rollback. Forgejo changes its database when it is
# updated, and the old version then refuses to start with it.
{ config, lib, pkgs, ... }:

let
  forgejo = config.services.forgejo;

  updateCopy = pkgs.writeShellApplication {
    name = "forgejo-update-copy";
    runtimeInputs = [ pkgs.coreutils pkgs.findutils pkgs.sqlite ];
    text = ''
      VERSION="${forgejo.package.version}"
      DATABASE="${forgejo.database.path}"
      COPY_DIR="${forgejo.stateDir}/update-copy"
      # A deploy decides within minutes. Later the copy would undo real work, so a manual return to
      # the old version then fails, and the copy has to be put back by hand.
      ROLLBACK_MINUTES=30
    '' + builtins.readFile ./update-copy.sh;
  };
in
{
  assertions = [{
    assertion = forgejo.database.type == "sqlite3";
    message = "update-copy.nix can copy only an SQLite database";
  }];

  # Before the module's own preStart, which migrates the database.
  systemd.services.forgejo.preStart = lib.mkBefore (lib.getExe updateCopy);
}
