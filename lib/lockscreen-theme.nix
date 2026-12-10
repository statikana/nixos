# Shared visual theme for both SDDM (login screen) and Hyprlock (idle/manual lock screen)
# so both screens render identically from a single source of truth.
{ pkgs }:
let
    background = pkgs.runCommand "lockscreen-background.png" { } ''
        ${pkgs.ffmpeg}/bin/ffmpeg -v error -i "${../assets/glassy_bands.png}" \
            -vf "gblur=sigma=24:steps=3,eq=saturation=1.17,lutrgb=r=val*0.72:g=val*0.72:b=val*0.72" \
            -frames:v 1 -update 1 "$out"
    '';
in
{
    inherit background;

    fontFamily = "JetBrainsMono Nerd Font";
    fontFamilyBold = "JetBrainsMono Nerd Font Bold";

    # Font sizes (points at 96 DPI in both Hyprlock/Pango and SDDM/Qt6)
    clockSize = 68;
    dateSize = 17;
    userSize = 14;
    inputFontSize = 14;

    # Vertical offsets from screen center (Hyprlock convention: +Y is up, -Y is down)
    clockOffsetY = 175;
    dateOffsetY = 98;
    userOffsetY = -18;
    inputOffsetY = -76;

    # Password input geometry
    inputWidth = 340;
    inputHeight = 52;
    inputRadius = 8;
    inputBorderWidth = 2;

    placeholderText = "Enter password...";

    # Catppuccin Mocha + Steel-Blue palette (Hyprlock rgba() & Qt #AARRGGBB)
    colors = {
        base = {
            rgba = "rgba(17, 17, 27, 1.0)";
            qt = "#FF11111B";
        };
        clock = {
            rgba = "rgba(205, 214, 244, 0.96)";
            qt = "#F5CDD6F4";
        };
        date = {
            rgba = "rgba(166, 173, 200, 0.90)";
            qt = "#E6A6ADC8";
        };
        user = {
            rgba = "rgba(137, 180, 250, 0.92)";
            qt = "#EB89B4FA";
        };
        inputBg = {
            rgba = "rgba(22, 22, 34, 0.88)";
            qt = "#E0161622";
        };
        inputBorder = {
            rgba = "rgba(137, 180, 250, 0.65)";
            qt = "#A689B4FA";
        };
        inputText = {
            rgba = "rgba(205, 214, 244, 1.0)";
            qt = "#FFCDD6F4";
        };
        placeholder = {
            rgba = "rgba(166, 173, 200, 0.60)";
            qt = "#99A6ADC8";
        };
        checking = {
            rgba = "rgba(116, 199, 236, 0.85)";
            qt = "#D974C7EC";
        };
        fail = {
            rgba = "rgba(243, 139, 168, 0.90)";
            qt = "#E6F38BA8";
        };
        capslock = {
            rgba = "rgba(249, 226, 175, 0.90)";
            qt = "#E6F9E2AF";
        };
    };
}
