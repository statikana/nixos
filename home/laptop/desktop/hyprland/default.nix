{ pkgs, ... }: {
    # polkit auth prompts
    services.hyprpolkitagent.enable = true;

    # Unified cursor theme across Hyprland (hyprcursor), GTK 2/3/4, Qt, and XWayland.
    # Replaces Hyprland's built-in fallback cursor (which is tiny and missing many poses)
    # with Bibata-Modern-Classic (high-contrast dark body + white outline, all poses).
    home.pointerCursor = {
        enable = true;
        name = "Bibata-Modern-Classic";
        package = pkgs.bibata-cursors;
        size = 28;
        gtk.enable = true;
        x11.enable = true;
        hyprcursor.enable = true;
    };

    # https://wiki.nixos.org/wiki/Hyprland#Display_Manager_Support
    wayland.windowManager.hyprland = {
        # system side (programs.hyprland, UWSM) is in modules/laptop/desktop/hyprland.nix
        enable = true;
        xwayland.enable = true;
        systemd.enable = false; # handled by uwsm
        configType = "lua";

        extraLuaFiles = {
            appearance = ./appearance.lua;
            binds = ./binds.lua;
            display = ./display.lua;
            input = ./input.lua;
            permissions = ./permissions.lua;
            programs = ./programs.lua;
        };
        plugins = [ ];

        # don't install again
        package = null;
        portalPackage = null;
    };
}
