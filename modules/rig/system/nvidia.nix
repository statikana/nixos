# RTX 4090, headless. Same pinned driver as the laptop (lib/nvidia.nix), open kernel
# modules (NVIDIA's pick for RTX 40-series), no PRIME. The card can't be powered off on
# a desktop board; persistenced keeps it in its lowest idle state.
{ config, pkgs, ... }:
let
    nv = import ../../../lib/nvidia.nix { inherit pkgs config; };
in
{
    hardware.graphics.enable = true;
    services.xserver.videoDrivers = [ "nvidia" ]; # loads the driver; no X server runs

    hardware.nvidia = {
        package = nv.driver;
        open = true;
        modesetting.enable = true;
        nvidiaPersistenced = true;
        nvidiaSettings = false;
    };

    environment.systemPackages = [
        nv.smiFixed
        pkgs.nvtopPackages.nvidia
    ];
}
