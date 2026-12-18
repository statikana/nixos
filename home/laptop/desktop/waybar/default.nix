# Waybar + the GTK4 flyout panel and the background listeners the bar relies on.
#
# ~/.config/waybar/{config.jsonc,style.css} are symlinks straight into this repo
# (./full or ./minimal) so edits apply live; home/laptop/scripts/waybar-switch.sh swaps them.
{ pkgs, lib, ... }:
let
    waybarDir = "/home/ryan/nixos/home/laptop/desktop/waybar";
    scriptsDir = "/home/ryan/nixos/home/laptop/scripts";

    flyoutPython = pkgs.python3.withPackages (ps: [ ps.pygobject3 ]);
    flyoutTypelibs = lib.makeSearchPath "lib/girepository-1.0" [
        pkgs.gtk4
        pkgs.gtk4-layer-shell
        pkgs.gobject-introspection
        pkgs.pango.out
        pkgs.gdk-pixbuf
        pkgs.harfbuzz
        pkgs.graphene
        pkgs.glib.out
    ];
    waybarFlyoutPython = pkgs.writeShellScriptBin "waybar-flyout-python" ''
        export LD_PRELOAD="${pkgs.gtk4-layer-shell}/lib/libgtk4-layer-shell.so''${LD_PRELOAD:+:$LD_PRELOAD}"
        export LD_LIBRARY_PATH="${pkgs.gtk4-layer-shell}/lib:${pkgs.gtk4}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        export GI_TYPELIB_PATH="${flyoutTypelibs}''${GI_TYPELIB_PATH:+:$GI_TYPELIB_PATH}"
        exec "${flyoutPython}/bin/python3" "$@"
    '';
in
{
    programs.waybar = {
        enable = true;
    };

    home.packages = [
        waybarFlyoutPython
    ];

    # Make sure the live-config symlinks exist and point into the repo; keeps the
    # current full/minimal choice, falls back to minimal if missing or dangling.
    home.activation.linkWaybarConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        cfg="$HOME/.config/waybar"
        profile=minimal
        case "$(readlink "$cfg/config.jsonc" 2>/dev/null)" in
            ${waybarDir}/full/*) profile=full ;;
        esac
        run mkdir -p "$cfg"
        for f in config.jsonc style.css; do
            if [ ! -e "$cfg/$f" ] || [ -L "$cfg/$f" ]; then
                run ln -sfn "${waybarDir}/$profile/$f" "$cfg/$f"
            fi
        done
    '';

    # drives signal 8 to waybar's workspace buttons on actual workspace change,
    # replacing the old 0.3s poll (see scripts/workspace/workspace-listener.sh)
    systemd.user.services.workspace-listener = {
        Unit = {
            Description = "Signal waybar on Hyprland workspace change";
            After = [ "graphical-session.target" ];
            PartOf = [ "graphical-session.target" ];
        };
        Service = {
            ExecStart = "${scriptsDir}/workspace/workspace-listener.sh";
            Restart = "on-failure";
            RestartSec = 2;
        };
        Install = {
            WantedBy = [ "graphical-session.target" ];
        };
    };

    # 165Hz on AC, 60Hz on battery -- see scripts/power/refresh-rate-listener.sh
    systemd.user.services.refresh-rate-listener = {
        Unit = {
            Description = "Switch display refresh rate on AC/battery change";
            After = [ "graphical-session.target" ];
            PartOf = [ "graphical-session.target" ];
        };
        Service = {
            ExecStart = "${scriptsDir}/power/refresh-rate-listener.sh";
            Restart = "on-failure";
            RestartSec = 2;
        };
        Install = {
            WantedBy = [ "graphical-session.target" ];
        };
    };
}
