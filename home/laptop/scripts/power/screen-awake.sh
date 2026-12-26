#!/usr/bin/env bash
# Keep the screen awake by holding a systemd idle inhibitor, which hypridle honors
# (ignore_systemd_inhibit defaults to false). Stopping hypridle.service instead didn't
# stick: every home-manager switch runs sd-switch, which starts wanted-but-stopped user
# units again. A transient systemd-run unit has no unit file, so sd-switch leaves it be.
# hypridle also keeps running, so it still locks before suspend while this is on.
#
# Usage:
#   screen-awake.sh <awake|on|auto|off|toggle|status>

set -uo pipefail

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR}/bus}"
export PATH="/run/wrappers/bin:/home/ryan/.nix-profile/bin:/etc/profiles/per-user/ryan/bin:/run/current-system/sw/bin:${PATH:-}"

if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [ -d "$XDG_RUNTIME_DIR/hypr" ]; then
    export HYPRLAND_INSTANCE_SIGNATURE="$(ls -1 "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -n 1 || true)"
fi

UNIT_NAME="waybar-screen-awake"
UNIT="${UNIT_NAME}.service"

is_active() {
    systemctl --user is-active --quiet "$UNIT"
}

notify() {
    command -v hyprctl >/dev/null 2>&1 || return 0
    [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
    hyprctl notify 1 2500 "$1" "$2" >/dev/null 2>&1 || true
}

enable_awake() {
    is_active && return 0
    systemctl --user reset-failed "$UNIT" >/dev/null 2>&1 || true
    systemd-run --user --collect \
        --unit="$UNIT_NAME" \
        --description="Keep the screen awake (idle inhibitor)" \
        "$(command -v systemd-inhibit)" \
            --what=idle \
            --who="Waybar Flyout" \
            --why="Stay Awake" \
            --mode=block \
            "$(command -v sleep)" infinity >/dev/null 2>&1
    pkill -x -RTMIN+12 '(\.waybar-wrapped|waybar)' 2>/dev/null || true
    notify "rgb(ffd866)" "Screen Idle: Staying awake"
}

disable_awake() {
    local was_active=0
    if is_active; then
        was_active=1
        systemctl --user stop "$UNIT" >/dev/null 2>&1 || true
    fi
    systemctl --user reset-failed "$UNIT" >/dev/null 2>&1 || true
    pkill -x -RTMIN+12 '(\.waybar-wrapped|waybar)' 2>/dev/null || true
    if [ "$was_active" -eq 1 ]; then
        notify "rgb(939293)" "Screen Idle: Normal auto dim/lock restored"
    fi
}

case "${1:-status}" in
    awake|on|enable) enable_awake ;;
    auto|off|disable) disable_awake ;;
    toggle)
        if is_active; then disable_awake; else enable_awake; fi
        ;;
    status)
        if is_active; then echo "awake"; else echo "auto"; fi
        ;;
    *)
        echo "Usage: $0 <awake|on|auto|off|toggle|status>" >&2
        exit 2
        ;;
esac
