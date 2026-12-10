# Hyprlock (lock screen, shares its look with SDDM via lib/lockscreen-theme.nix)
# and Hypridle (dim -> lock -> backlight off, plus sleep/resume handling).
{ pkgs, ... }:
let
    lockscreen = import ../../lib/lockscreen-theme.nix { inherit pkgs; };
    brightnessctl = "${pkgs.brightnessctl}/bin/brightnessctl -d intel_backlight";
    hyprctl = "${pkgs.hyprland}/bin/hyprctl";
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
    # Hyprland 0.56.2 wedges DRM/input routing on eDP-1 whenever the system enters
    # s2idle / nvidia-suspend's VT switch while an ext_session_lock_v1 surface (hyprlock)
    # is active, whereas suspending unlocked succeeds 100% of the time. Keep the panel
    # dark across sleep via backlight=0, tear down any pre-existing idle hyprlock via
    # Hyprland's hl.clear_crashed_lockscreen() before suspend starts, and lock cleanly
    # after nvidia-resume finishes RestoreVT and the lid is open.
    beforeSleepScript = pkgs.writeShellScript "hypridle-before-sleep" ''
        pidfile="''${XDG_RUNTIME_DIR:-/tmp}/hypridle-after-sleep.pid"
        if [ -f "$pidfile" ]; then
            old_pid="$(${pkgs.coreutils}/bin/cat "$pidfile" 2>/dev/null || true)"
            if [ -n "$old_pid" ]; then
                kill "$old_pid" 2>/dev/null || true
            fi
            ${pkgs.coreutils}/bin/rm -f "$pidfile"
        fi

        cur="$(${brightnessctl} g 2>/dev/null || echo 0)"
        if [ "$cur" -gt 10 ]; then
            ${brightnessctl} -s set 0 >/dev/null 2>&1 || true
        else
            ${brightnessctl} set 0 >/dev/null 2>&1 || true
        fi

        if ${pkgs.procps}/bin/pgrep -x hyprlock >/dev/null 2>&1; then
            echo "[before-sleep] clearing active idle hyprlock before suspend"
            ${pkgs.procps}/bin/pkill -9 -x hyprlock || true
            for _ in $(${pkgs.coreutils}/bin/seq 1 20); do
                if ! ${pkgs.procps}/bin/pgrep -x hyprlock >/dev/null 2>&1; then
                    break
                fi
                ${pkgs.coreutils}/bin/sleep 0.05
            done
            for _ in $(${pkgs.coreutils}/bin/seq 1 10); do
                out="$(${hyprctl} eval 'hl.clear_crashed_lockscreen()' 2>&1 || true)"
                case "$out" in
                    ok|"error:"*"session is not locked"*)
                        break
                        ;;
                esac
                ${pkgs.coreutils}/bin/sleep 0.05
            done
        fi
    '';
    afterSleepScript = pkgs.writeShellScript "hypridle-after-sleep" ''
        pidfile="''${XDG_RUNTIME_DIR:-/tmp}/hypridle-after-sleep.pid"
        if [ -f "$pidfile" ]; then
            old_pid="$(${pkgs.coreutils}/bin/cat "$pidfile" 2>/dev/null || true)"
            if [ -n "$old_pid" ] && [ "$old_pid" != "$$" ]; then
                kill "$old_pid" 2>/dev/null || true
            fi
        fi
        echo "$$" > "$pidfile"
        trap '${pkgs.coreutils}/bin/rm -f "$pidfile"' EXIT

        # Wait for nvidia-resume.service to finish RestoreVT (switching back from tty63
        # to Hyprland's VT). PrepareForSleep(false) fires ~750ms earlier when user.slice thaws.
        for _ in $(${pkgs.coreutils}/bin/seq 1 100); do
            active_tty="$(${pkgs.coreutils}/bin/cat /sys/class/tty/tty0/active 2>/dev/null || true)"
            if [ "$active_tty" != "tty63" ] \
                && [ ! -f /var/run/nvidia-sleep/Xorg.vt_number ] \
                && ! /run/current-system/sw/bin/systemctl is-active --quiet nvidia-resume.service; then
                break
            fi
            ${pkgs.coreutils}/bin/sleep 0.1
        done

        # If this was a spurious wakeup while the lid is still closed, do NOT launch
        # hyprlock or turn on the backlight — stay dark and unlocked so systemd-logind
        # re-suspends cleanly. If the user opens the lid before re-suspend, continue.
        if ${pkgs.gnugrep}/bin/grep -qi closed /proc/acpi/button/lid/*/state 2>/dev/null; then
            echo "[after-sleep] lid closed (spurious wakeup), waiting without locking"
            for _ in $(${pkgs.coreutils}/bin/seq 1 120); do
                if ! ${pkgs.gnugrep}/bin/grep -qi closed /proc/acpi/button/lid/*/state 2>/dev/null; then
                    break
                fi
                ${pkgs.coreutils}/bin/sleep 0.25
            done
            if ${pkgs.gnugrep}/bin/grep -qi closed /proc/acpi/button/lid/*/state 2>/dev/null; then
                exit 0
            fi
        fi

        # Give Hyprland/Aquamarine time to reclaim DRM master and re-initialize eDP-1
        # cleanly on its own (without calling dpms("on")).
        ${pkgs.coreutils}/bin/sleep 2.0

        echo "[after-sleep] vt=$(${pkgs.coreutils}/bin/cat /sys/class/tty/tty0/active 2>/dev/null || echo unknown) locking session"
        if ! ${pkgs.procps}/bin/pgrep -x hyprlock >/dev/null 2>&1; then
            /run/current-system/sw/bin/loginctl lock-session >/dev/null 2>&1 || true
            for _ in $(${pkgs.coreutils}/bin/seq 1 20); do
                if ${pkgs.procps}/bin/pgrep -x hyprlock >/dev/null 2>&1; then
                    break
                fi
                ${pkgs.coreutils}/bin/sleep 0.05
            done
            ${pkgs.coreutils}/bin/sleep 0.3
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
                inhibit_sleep = 1; # wait for before_sleep_cmd only (do NOT lock before sleep)
                before_sleep_cmd = "${beforeSleepScript}";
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
                    # Turn off the panel backlight instead of DPMS-off, and do NOT auto-suspend
                    # after locking: Hyprland 0.56.2 wedges eDP-1 on resume whenever s2idle runs
                    # while ext_session_lock_v1 (hyprlock) is already active.
                    timeout = 330; # 5.5 min: screen backlight off (keep saved brightness from 150s)
                    on-timeout = "${brightnessctl} set 0";
                    on-resume = "${restoreBacklightScript}";
                }
            ];
        };
    };
}
