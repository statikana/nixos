# System side of Hyprland (UWSM session). User config is in home/desktop/hyprland.
{ pkgs, ... }:
{
    programs.hyprland = {
        enable = true;
        withUWSM = true;
        xwayland.enable = true;
    };

    environment.systemPackages = [ pkgs.hyprland ];

    # Electron/Chromium apps use native Wayland
    environment.sessionVariables.NIXOS_OZONE_WL = "1";
}
