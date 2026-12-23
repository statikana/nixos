# Host entry point for the rig: the always-on home server (Ryzen 7 9850X3D, RTX 4090,
# 32 GB). Dual-boots with Windows 11 on the same NVMe; NixOS owns two partitions it
# added in the free space (see disk.nix). Plan: Cosmo Drive > Homelab.
#
# Shared modules: ../../modules/common and ../../home/common.
# Rig-only modules: ../../modules/rig. Install: ./INSTALL.md.
{ inputs, ... }:
{
    imports = [
        ./hardware-configuration.nix
        ./disk.nix
        ../../modules/common
        ../../modules/rig
    ];

    networking.hostName = "rig";

    home-manager = {
        useGlobalPkgs = true;
        backupFileExtension = "hm-bak";
        extraSpecialArgs = { inherit inputs; };
        users.ryan = {
            imports = [ ../../home/common ];
            # Smallest supported home-manager version for this machine, don't change
            home.stateVersion = "26.11";
            home.enableNixpkgsReleaseCheck = false;
        };
    };

    # Smallest supported version of NixOS, don't change
    system.stateVersion = "26.11";
}
