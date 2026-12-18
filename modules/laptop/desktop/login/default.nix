# Login screen (SDDM) + PAM keyring unlock for SDDM and Hyprlock.
{ pkgs, ... }:
let
    lockscreen = import ../../../../lib/lockscreen-theme.nix { inherit pkgs; };
    sddmTheme = import ./sddm-theme.nix { inherit pkgs lockscreen; };
in
{
    services.displayManager = {
        defaultSession = "hyprland-uwsm";
        sddm = {
            enable = true;
            package = pkgs.kdePackages.sddm;
            wayland.enable = true;
            enableHidpi = true;
            theme = "catppuccin-glassy";
            extraPackages = [
                sddmTheme
                pkgs.kdePackages.qtsvg.out
                pkgs.kdePackages.qtdeclarative.out
            ];
            settings.Theme = {
                CursorTheme = "Bibata-Modern-Classic";
                CursorSize = 28;
            };
        };
    };

    environment.systemPackages = [
        sddmTheme
        pkgs.bibata-cursors
    ];
    environment.pathsToLink = [ "/share/icons" ];

    security.pam.services = {
        sddm.enableGnomeKeyring = true;
        hyprlock.enableGnomeKeyring = true;
    };
}
