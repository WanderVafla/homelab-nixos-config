# Where the repository with this configuration lives: in Forgejo on this server.
{ config, lib, ... }:

let
  forgejo = config.services.forgejo;
  cfg = config.homelab.repository;

  constant = type: default: description: lib.mkOption {
    inherit type default description;
    readOnly = true;
  };
in
{
  options.homelab.repository = {
    owner = constant lib.types.str "vladyslav" "The owner's Forgejo account.";
    name = constant lib.types.str "homelab-nixos-config" "Name of the repository.";
    path = constant lib.types.str
      "${forgejo.repositoryRoot}/${cfg.owner}/${cfg.name}.git"
      "The bare repository on disk.";
    webUrl = constant lib.types.str
      "${forgejo.settings.server.ROOT_URL}${cfg.owner}/${cfg.name}"
      "Web page of the repository, as the owner opens it.";
  };
}
