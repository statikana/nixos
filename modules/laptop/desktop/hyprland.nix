# System side of Hyprland (UWSM session). User config is in home/laptop/desktop/hyprland.
{ ... }:
{
    programs.hyprland = {
        enable = true;
        withUWSM = true;
        xwayland.enable = true;
    };

    # Electron/Chromium apps use native Wayland
    environment.sessionVariables.NIXOS_OZONE_WL = "1";
}
