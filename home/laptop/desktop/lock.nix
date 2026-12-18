# Hyprlock (lock screen, shares its look with SDDM via lib/lockscreen-theme.nix)
# and Hypridle (dim -> lock -> backlight off, plus sleep/resume handling).
{ pkgs, ... }:
let
    lockscreen = import ../../../lib/lockscreen-theme.nix { inherit pkgs; };
    brightnessctl = "${pkgs.brightnessctl}/bin/brightnessctl -d intel_backlight";
    restoreBacklightScript = pkgs.writeShellScript "hypridle-restore-backlight" ''
        cur="$(${brightnessctl} g 2>/dev/null || echo 0)"
        if [ "$cur" -le 10 ]; then
            ${brightnessctl} -r >/dev/null 2>&1 || true
        fi
        cur="$(${brightnessctl} g 2>/dev/null || echo 0)"
        if [ "$cur" -le 10 ]; then
            ${brightnessctl} set 50% >/dev/null 2>&1 || true
        fi
    '';
    # The session is locked before sleep (inhibit_sleep = 3 below), so resume only has
    # to bring the panel back if idle dimming left it dark. Skip that on a spurious
    # wakeup with the lid still closed.
    afterSleepScript = pkgs.writeShellScript "hypridle-after-sleep" ''
        if ${pkgs.gnugrep}/bin/grep -qi closed /proc/acpi/button/lid/*/state 2>/dev/null; then
            exit 0
        fi
        ${restoreBacklightScript}
    '';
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
                # 12-hour Clock (10s interval avoids 1s $TIME async resource race on resume)
                {
                    monitor = "";
                    text = "cmd[update:10000] date +'%I:%M %p'";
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
                # Lock before every suspend and hold the sleep inhibitor until hyprlock
                # reports the session locked, so the desktop is never visible on wake.
                # This used to wedge eDP-1 while nvidia-suspend switched to tty63; with
                # hardware.nvidia.powerManagement.kernelSuspendNotifier there is no VT switch.
                before_sleep_cmd = "loginctl lock-session";
                inhibit_sleep = 3;
                after_sleep_cmd = "${afterSleepScript}";
            };

            listener = [
                {
                    timeout = 150; # 2.5 min: dim backlight
                    on-timeout = "${brightnessctl} -s set 10";
                    on-resume = "${restoreBacklightScript}";
                }
                {
                    timeout = 300; # 5 min: lock
                    on-timeout = "loginctl lock-session";
                }
                {
                    # Turn off the panel backlight instead of DPMS-off, and no auto-suspend
                    # after locking: sleep is lid close / manual only.
                    timeout = 330; # 5.5 min: screen backlight off (keep saved brightness from 150s)
                    on-timeout = "${brightnessctl} set 0";
                    on-resume = "${restoreBacklightScript}";
                }
            ];
        };
    };
}
