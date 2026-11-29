{ pkgs, ... }:
let
    lockscreen = import ../../modules/_lockscreen-theme.nix { inherit pkgs; };
in
{
    programs.hyprlock = {
        enable = true;
        settings = {
            general = {
                hide_cursor = true;
                ignore_empty_input = true;
                immediate_render = true;
            };

            # Disable fadeIn/fadeOut animations so Hyprlock cannot get stuck mid-fade across
            # suspend/resume or hang waiting for fadeOut frame callbacks after PAM succeeds.
            animations = {
                enabled = false;
            };

            auth = {
                pam = {
                    enabled = true;
                    module = "hyprlock";
                };
            };

            background = [
                {
                    monitor = "";
                    path = "${lockscreen.background}";
                    color = lockscreen.colors.base.rgba;
                    blur_passes = 0;
                    brightness = 1.0;
                }
            ];

            label = [
                # 12-hour Clock
                {
                    monitor = "";
                    text = "$TIME12";
                    color = lockscreen.colors.clock.rgba;
                    font_size = lockscreen.clockSize;
                    font_family = lockscreen.fontFamilyBold;
                    position = "0, ${toString lockscreen.clockOffsetY}";
                    halign = "center";
                    valign = "center";
                }
                # Date Subtitle
                {
                    monitor = "";
                    text = "cmd[update:60000] date +'%A, %B %-d'";
                    color = lockscreen.colors.date.rgba;
                    font_size = lockscreen.dateSize;
                    font_family = lockscreen.fontFamily;
                    position = "0, ${toString lockscreen.dateOffsetY}";
                    halign = "center";
                    valign = "center";
                }
                # User Header
                {
                    monitor = "";
                    text = "󰌾  $USER";
                    color = lockscreen.colors.user.rgba;
                    font_size = lockscreen.userSize;
                    font_family = lockscreen.fontFamily;
                    position = "0, ${toString lockscreen.userOffsetY}";
                    halign = "center";
                    valign = "center";
                }
            ];

            input-field = [
                {
                    monitor = "";
                    size = "${toString lockscreen.inputWidth}, ${toString lockscreen.inputHeight}";
                    position = "0, ${toString lockscreen.inputOffsetY}";
                    halign = "center";
                    valign = "center";
                    outline_thickness = lockscreen.inputBorderWidth;
                    rounding = lockscreen.inputRadius;
                    dots_size = 0.26;
                    dots_spacing = 0.22;
                    dots_center = true;
                    outer_color = lockscreen.colors.inputBorder.rgba;
                    inner_color = lockscreen.colors.inputBg.rgba;
                    font_color = lockscreen.colors.inputText.rgba;
                    font_family = lockscreen.fontFamily;
                    check_color = lockscreen.colors.checking.rgba;
                    fail_color = lockscreen.colors.fail.rgba;
                    fail_text = "<i>$FAIL ($ATTEMPTS)</i>";
                    capslock_color = lockscreen.colors.capslock.rgba;
                    placeholder_text = ''<span foreground="##a6adc8" alpha="60%">${lockscreen.placeholderText}</span>'';
                    fade_on_empty = false;
                }
            ];
        };
    };

    services.hypridle = {
        enable = true;
        settings = {
            general = {
                lock_cmd = "pidof hyprlock || hyprlock";
                before_sleep_cmd = "loginctl lock-session && sleep 0.5";
                after_sleep_cmd = "sleep 0.5 && hyprctl dispatch 'hl.dsp.dpms(\"on\")'";
            };

            listener = [
                {
                    timeout = 150; # 2.5 min: dim backlight
                    on-timeout = "${pkgs.brightnessctl}/bin/brightnessctl -s set 10";
                    on-resume = "${pkgs.brightnessctl}/bin/brightnessctl -r";
                }
                {
                    timeout = 300; # 5 min: lock
                    on-timeout = "loginctl lock-session";
                }
                {
                    timeout = 330; # 5.5 min: screen off
                    on-timeout = "hyprctl dispatch 'hl.dsp.dpms(\"off\")'";
                    on-resume = "hyprctl dispatch 'hl.dsp.dpms(\"on\")'";
                }
                {
                    timeout = 900; # 15 min: suspend
                    on-timeout = "systemctl suspend";
                }
            ];
        };
    };
}
