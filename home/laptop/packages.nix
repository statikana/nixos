# Desktop-session tools for the Hyprland session. System-wide CLI/apps are in
# modules/laptop/software/packages.nix.
{ pkgs, inputs, ... }:
{
    home.packages = with pkgs; [
        inputs.rig-runner.packages.${pkgs.stdenv.hostPlatform.system}.default # peckhamr.com rig runner CLI (check / once); the service runs on the rig (modules/rig/site/runner.nix)
        # `cosmo`: Cosmo Drive from the terminal (ls, find, cat, put, write, edit, mv, rm...).
        # Claude Code / opencode learn it from the `cosmo` skill (~/.claude/skills/cosmo).
        (writeShellScriptBin "cosmo" ''exec ${python3}/bin/python3 ${./scripts/cosmo}/cosmo.py "$@"'')
        # `on-rig cargo test`: runs a command from the project you're in on the rig.
        (writeShellApplication {
            name = "on-rig";
            runtimeInputs = [
                git
                openssh
                rsync
                util-linux
            ];
            text = builtins.readFile ./scripts/on-rig.sh;
        })
        wl-clipboard # CLI copy paste
        hyprshot # screenshots
        brightnessctl
        hyprpaper # wallpapers
        wofi # launcher

        hyprshade # idrk
        # Starts through the laptop's own Tor. The package is there for its menu entry and icon.
        (symlinkJoin {
            name = "tor-browser";
            paths = [
                (writeShellApplication {
                    name = "tor-browser";
                    runtimeInputs = [ libnotify ];
                    runtimeEnv.TOR_BROWSER = pkgs.tor-browser;
                    text = builtins.readFile ./scripts/privacy/tor-browser.sh;
                })
                pkgs.tor-browser
            ];
        })
        hyprsunset # native Wayland blue-light / night-light filter
        mako # lightweight Wayland notification daemon
        libnotify # notify-send CLI
        grim # Wayland screenshot grabber (used by cosmo-send.sh)
        slurp # Wayland region selector (used by cosmo-send.sh)
        wev # wayland events
        playerctl # audio stuff
        pavucontrol # GUI audio fallback
        hyprpicker # colors
        cliphist
        peazip
        wiremix # TUI pipewire mixer, replaces pavucontrol on waybar left-click
        bibata-cursors # cursor theme (configured in home/laptop/desktop/hyprland)
        adwaita-icon-theme # Standard GTK icon/cursor fallback
    ];
}
