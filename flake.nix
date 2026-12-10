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

        claude-desktop.url = "github:danielbodart/claude-desktop";
    };

    outputs =
        {
            nixpkgs,
            home-manager,
            claude-desktop,
            ...
        }@inputs:
        {
            nixosConfigurations.ryan-nixos = nixpkgs.lib.nixosSystem {
                specialArgs = { inherit inputs; };
                modules = [
                    ./hosts/ryan-nixos
                    home-manager.nixosModules.home-manager
                    claude-desktop.nixosModules.default
                ];
            };
        };
}
