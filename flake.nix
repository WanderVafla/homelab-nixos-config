{
  description = "Homelab NixOS Configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    agenix.url = "github:ryantm/agenix";
    agenix.inputs.nixpkgs.follows = "nixpkgs";
    # Pinned to a release: upstream supports Nix on a best-effort basis and main may break.
    # No nixpkgs follows: the uv2nix Python set is tested against upstream's own nixpkgs pin.
    hermes-agent.url = "github:NousResearch/hermes-agent/v0.23.1";
  };

  outputs = { self, nixpkgs, agenix, ... }@inputs:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      # Tests that need no server and no network; homelab-deploy runs them with `nix flake check`.
      checks.${system} = {
        approval-bot = pkgs.callPackage ./modules/base/approval-bot/tests { };
        agent-files = pkgs.callPackage ./modules/base/deploy/tests/agent-files.nix { };
        deploy-fetch = pkgs.callPackage ./modules/base/deploy/tests { };
      };

      # Tests in a virtual machine: too slow for a deploy, run them on the laptop with `nix build`.
      # In legacyPackages, because `nix flake check` evaluates everything in packages.
      legacyPackages.${system} = {
        deploy-trigger-test = pkgs.callPackage ./modules/base/deploy/tests/trigger.nix { };
        forgejo-source-test = pkgs.callPackage ./modules/services/forgejo/tests/source.nix { };
      };

      nixosConfigurations.homelab-server = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          agenix.nixosModules.default
          ./configuration.nix
        ];
      };
    };
}
