{
    description = "ryan nixos system configuration";

    inputs = {
        nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

        # pinned nixpkgs revision that ships opencode 1.18.x
        nixpkgs-opencode.url = "github:NixOS/nixpkgs/c27cdad491a991b11ed731760aa2ef8db0cb0410";

        home-manager = {
            url = "github:nix-community/home-manager/release-26.11";
            inputs.nixpkgs.follows = "nixpkgs";
        };

        # encrypted secrets (modules/core/sops.nix, secrets/)
        sops-nix = {
            url = "github:Mic92/sops-nix";
            inputs.nixpkgs.follows = "nixpkgs";
        };

        # peckhamr.com rig runner (~/statikana/rig-runner): sandboxed TeX-to-PDF jobs (home/rig-runner.nix)
        # Update after runner commits: nix flake update rig-runner
        rig-runner = {
            url = "git+file:///home/ryan/statikana/rig-runner";
            inputs.nixpkgs.follows = "nixpkgs";
        };

        # prebuilt nix-index database for `,` (comma) and command-not-found
        nix-index-database = {
            url = "github:nix-community/nix-index-database";
            inputs.nixpkgs.follows = "nixpkgs";
        };
    };

    outputs =
        {
            nixpkgs,
            home-manager,
            ...
        }@inputs:
        {
            nixosConfigurations.ryan-nixos = nixpkgs.lib.nixosSystem {
                specialArgs = { inherit inputs; };
                modules = [
                    ./hosts/ryan-nixos
                    home-manager.nixosModules.home-manager
                ];
            };
        };
}
