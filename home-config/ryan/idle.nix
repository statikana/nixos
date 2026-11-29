{ pkgs, ... }:
let
    lockscreen = import ../../modules/_lockscreen-theme.nix { inherit pkgs; };
    brightnessctl = "${pkgs.brightnessctl}/bin/brightnessctl -d intel_backlight";
    hyprctl = "${pkgs.hyprland}/bin/hyprctl";
    afterSleepScript = pkgs.writeShellScript "hypridle-after-sleep" ''
        # Wait for nvidia-resume.service to finish RestoreVT (switching back from tty63
        # to Hyprland's VT) before touching Hyprland or spawning a fresh hyprlock.
        # PrepareForSleep(false) fires as soon as systemd-sleep thaws user.slice, which
        # races ahead of nvidia-resume.service by ~500-800ms.
        for _ in $(${pkgs.coreutils}/bin/seq 1 100); do
            active_tty="$(${pkgs.coreutils}/bin/cat /sys/class/tty/tty0/active 2>/dev/null || true)"
            if [ "$active_tty" != "tty63" ] \
                && [ ! -f /var/run/nvidia-sleep/Xorg.vt_number ] \
                && ! /run/current-system/sw/bin/systemctl is-active --quiet nvidia-resume.service; then
                break
            fi
            ${pkgs.coreutils}/bin/sleep 0.1
        done
        ${pkgs.coreutils}/bin/sleep 0.3

        if [ "$(${brightnessctl} g)" -le 10 ]; then
            ${brightnessctl} -r || ${brightnessctl} set 50%
        fi
        ${hyprctl} dispatch 'hl.dsp.dpms("on")'

        # Respawn hyprlock with a fresh Wayland surface now that Hyprland owns the active
        # VT and DRM master again, so a pre-suspend wl_surface.frame callback stranded
        # across nvidia-suspend's VT switch can never stall rendering or block unlock.
        if ${pkgs.procps}/bin/pgrep -x hyprlock >/dev/null 2>&1; then
            ${hyprctl} eval 'hl.config({ misc = { allow_session_lock_restore = true } })' >/dev/null 2>&1 || true
            if ${hyprctl} getoption misc:allow_session_lock_restore 2>/dev/null | ${pkgs.gnugrep}/bin/grep -q 'bool: true'; then
                echo "[after-sleep] vt=$(${pkgs.coreutils}/bin/cat /sys/class/tty/tty0/active 2>/dev/null || echo unknown) respawning hyprlock"
                ${pkgs.procps}/bin/pkill -9 -x hyprlock || true
                ${pkgs.coreutils}/bin/sleep 0.15
                ${pkgs.util-linux}/bin/setsid -f ${pkgs.hyprlock}/bin/hyprlock </dev/null >/dev/null 2>&1
            fi
        fi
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
                before_sleep_cmd = "loginctl lock-session && sleep 0.5";
                after_sleep_cmd = "${afterSleepScript}";
            };

            listener = [
                {
                    timeout = 150; # 2.5 min: dim backlight
                    on-timeout = "${brightnessctl} -s set 10";
                    on-resume = "${brightnessctl} -r";
                }
                {
                    timeout = 300; # 5 min: lock
                    on-timeout = "loginctl lock-session";
                }
                {
                    # Turn off the panel backlight instead of DPMS-off: on ThinkPad P1 Gen 5
                    # (Intel i915 + Hyprland/Aquamarine), entering s2idle suspend while eDP-1
                    # has DPMS=off wedges the CRTC black on wake even after dpms("on").
                    timeout = 330; # 5.5 min: screen backlight off (keep saved brightness from 150s)
                    on-timeout = "${brightnessctl} set 0";
                    on-resume = "${brightnessctl} -r || ${brightnessctl} set 50%";
                }
                {
                    timeout = 900; # 15 min: suspend
                    on-timeout = "systemctl suspend";
                }
            ];
        };
    };
}
