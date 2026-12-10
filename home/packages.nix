{ pkgs, ... }:
{
    services.hyprpolkitagent.enable = true;

    home.packages = with pkgs; [
        wl-clipboard # CLI copy paste
        hyprshot # screenshots
        brightnessctl
        hyprpaper # wallpapers
        wofi # launcher

        lm_sensors
        fanctl
        wirelesstools
        iw

        hyprshade # idrk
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
        bibata-cursors # Complete XCursor + Hyprcursor theme with all cursor poses
        adwaita-icon-theme # Standard GTK icon/cursor fallback
    ];
}
