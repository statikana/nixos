# Host entry point for the ThinkPad (ryan-nixos).
# System modules live in ../../modules, the home-manager profile in ../../home.
{ inputs, ... }:
{
    imports = [
        ./hardware-configuration.nix
        ../../modules
    ];

    networking.hostName = "ryan-nixos";

    home-manager = {
        useGlobalPkgs = true;
        backupFileExtension = "hm-bak";
        extraSpecialArgs = { inherit inputs; };
        users.ryan = import ../../home;
    };

    # Smallest supported version of NixOS, don't change
    system.stateVersion = "26.05";
}
