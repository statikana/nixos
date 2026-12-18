# Host entry point for the ThinkPad (ryan-nixos).
# Shared modules: ../../modules/common and ../../home/common.
# Laptop-only modules: ../../modules/laptop and ../../home/laptop.
{ inputs, ... }:
{
    imports = [
        ./hardware-configuration.nix
        ../../modules/common
        ../../modules/laptop
    ];

    networking.hostName = "ryan-nixos";

    home-manager = {
        useGlobalPkgs = true;
        backupFileExtension = "hm-bak";
        extraSpecialArgs = { inherit inputs; };
        users.ryan = {
            imports = [
                ../../home/common
                ../../home/laptop
            ];
            # Smallest supported home-manager version for this machine, don't change
            home.stateVersion = "26.05";
            home.enableNixpkgsReleaseCheck = false; # syabuuuuu
        };
    };

    # Smallest supported version of NixOS, don't change
    system.stateVersion = "26.05";
}
