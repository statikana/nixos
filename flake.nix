{
    description = "ryan nixos system configuration";

    inputs = {
        nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

        # pinned nixpkgs revision that ships opencode 1.18.x
        nixpkgs-opencode.url = "github:NixOS/nixpkgs/c27cdad491a991b11ed731760aa2ef8db0cb0410";

        # pinned nixpkgs revision that ships Ollama 0.40.25 (Qwen4 support starts at 0.40.21);
        # rig only, modules/rig/gpu/ml.nix
        nixpkgs-ollama.url = "github:NixOS/nixpkgs/958358e88db4a2bb86f4a9459acc1f4097193ada";

        home-manager = {
            url = "github:nix-community/home-manager/release-26.11";
            inputs.nixpkgs.follows = "nixpkgs";
        };

        # encrypted secrets (modules/common/core/sops.nix, secrets/)
        sops-nix = {
            url = "github:Mic92/sops-nix";
            inputs.nixpkgs.follows = "nixpkgs";
        };

        # peckhamr.com rig runner (~/statikana/rig-runner): sandboxed TeX-to-PDF jobs (modules/rig/site/runner.nix)
        # Update after runner commits: nix flake update rig-runner
        rig-runner = {
            url = "git+file:///home/ryan/statikana/rig-runner";
            inputs.nixpkgs.follows = "nixpkgs";
        };

        # Commander at peckhamr.com/magic and its rules engine (modules/rig/site/magic.nix)
        # Update after commits there: nix flake update magic-web mtg-engine
        magic-web = {
            url = "git+file:///home/ryan/statikana/magic-web";
            flake = false;
        };
        mtg-engine = {
            url = "git+file:///home/ryan/statikana/mtg-engine";
            flake = false;
        };

        # declarative disk layout (hosts/rig/disk.nix)
        disko = {
            url = "github:nix-community/disko";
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

            # the always-on home server (hosts/rig/README.md)
            nixosConfigurations.rig = nixpkgs.lib.nixosSystem {
                specialArgs = { inherit inputs; };
                modules = [
                    ./hosts/rig
                    home-manager.nixosModules.home-manager
                    inputs.disko.nixosModules.disko
                ];
            };

            # USB installer for the rig (hosts/rig-installer); build its isoImage
            nixosConfigurations.rig-installer = nixpkgs.lib.nixosSystem {
                system = "x86_64-linux";
                modules = [ ./hosts/rig-installer ];
            };
        };
}
