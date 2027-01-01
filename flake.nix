{
    description = "ryan nixos system configuration";

    inputs = {
        nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

        # pinned nixpkgs revision that ships opencode 1.18.x
        nixpkgs-opencode.url = "github:NixOS/nixpkgs/c27cdad491a991b11ed731760aa2ef8db0cb0410";

        # pinned nixpkgs revision that ships Antigravity CLI 1.6.2 (the release has 1.5.x, without
        # agy --no-server); laptop only, modules/laptop/software/packages.nix
        nixpkgs-antigravity.url = "github:NixOS/nixpkgs/c844c734907996d0ba3628f9b4815934b41e6248";

        # pinned nixpkgs revision that ships Ollama 0.40.25 (Qwen4 support starts at 0.40.21);
        # rig only, modules/rig/gpu/ml.nix
        nixpkgs-ollama.url = "github:NixOS/nixpkgs/958358e88db4a2bb86f4a9459acc1f4097193ada";

        # nixpkgs with a newer Claude Code than the release has; rig only, modules/rig/dev/dev.nix.
        # To update it: nix flake update nixpkgs-claude, then reb-rig
        nixpkgs-claude.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

        home-manager = {
            url = "github:nix-community/home-manager/release-26.11";
            inputs.nixpkgs.follows = "nixpkgs";
        };

        # encrypted secrets (modules/common/core/sops.nix, secrets/)
        sops-nix = {
            url = "github:Mic92/sops-nix";
            inputs.nixpkgs.follows = "nixpkgs";
        };

        # Ours, from GitHub, so what runs on the rig is always something that's pushed. The private ones
        # are fetched with git's own sign-in (gh). To put a new version live: ship NAME (ship.sh).

        # Jobs for peckhamr.com, sandboxed, and the vault service (modules/rig/site/runner.nix, modules/rig/vault)
        rig-runner = {
            url = "git+https://github.com/statikana/rig-runner?ref=main";
            inputs.nixpkgs.follows = "nixpkgs";
        };

        # Commander at peckhamr.com/magic and its rules engine (modules/rig/site/magic.nix). Its own
        # deploy.sh tests both, pushes, and updates these.
        magic-web = {
            url = "git+https://github.com/statikana/magic-web?ref=main";
            flake = false;
        };
        magic-engine = {
            url = "github:statikana/magic-engine";
            flake = false;
        };

        # The course planner at peckhamr.com/courses (modules/rig/site/courses.nix)
        courses = {
            url = "github:statikana/courses";
            flake = false;
        };

        # A small hourly check (modules/rig/da-check.nix)
        da-check = {
            url = "git+https://github.com/statikana/da-check?ref=main";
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

            # Whether anything gets out beside the rig's VPN, in virtual machines
            checks.x86_64-linux.rig-vpn = import ./modules/rig/settings/_vpn-test.nix {
                pkgs = nixpkgs.legacyPackages.x86_64-linux;
            };

            # Whether anything weaker than the laptop's lock gets out, the same way
            checks.x86_64-linux.egress-lock = import ./modules/laptop/networking/egress-lock/_test.nix {
                pkgs = nixpkgs.legacyPackages.x86_64-linux;
            };
        };
}
