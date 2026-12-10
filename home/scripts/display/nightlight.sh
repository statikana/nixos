#!/usr/bin/env bash
# Native Wayland Night Light controller via hyprsunset.
# Usage: nightlight.sh <toggle|on|off|step|status>

set -uo pipefail
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export PATH="/run/wrappers/bin:/home/ryan/.nix-profile/bin:/etc/profiles/per-user/ryan/bin:/run/current-system/sw/bin:${PATH:-}"

if [ -z "${WAYLAND_DISPLAY:-}" ]; then
    wl_sock=$(ls -1 "$XDG_RUNTIME_DIR"/wayland-* 2>/dev/null | grep -v '\.lock$' | head -n 1 || true)
    [ -n "$wl_sock" ] && export WAYLAND_DISPLAY="$(basename "$wl_sock")"
fi
if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [ -d "$XDG_RUNTIME_DIR/hypr" ]; then
    export HYPRLAND_INSTANCE_SIGNATURE="$(ls -1 "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -n 1 || true)"
fi

TEMP_FILE="$XDG_RUNTIME_DIR/nightlight-temp"
DEFAULT_TEMP=4000

current_temp() {
    local t
    t=$(cat "$TEMP_FILE" 2>/dev/null || echo "$DEFAULT_TEMP")
    case "$t" in
        4500|4000|3400) echo "$t" ;;
        *) echo "$DEFAULT_TEMP" ;;
    esac
}

is_running() {
    pgrep -x hyprsunset >/dev/null 2>&1
}

notify() {
    local color="$1"
    local msg="$2"
    command -v hyprctl >/dev/null 2>&1 || return 0
    [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
    hyprctl notify 1 2200 "$color" "$msg" >/dev/null 2>&1 || true
}

start_sunset() {
    local temp="${1:-$(current_temp)}"
    if ! command -v hyprsunset >/dev/null 2>&1; then
        notify "rgb(fc9867)" "Night Light: run nixos-rebuild to install hyprsunset"
        exit 1
    fi
    pkill -x hyprsunset >/dev/null 2>&1 || true
    sleep 0.05
    printf "%s\n" "$temp" > "$TEMP_FILE"
    setsid -f hyprsunset -t "$temp" >/dev/null 2>&1
    notify "rgb(ffd866)" "Night Light: ON (${temp}K)"
}

stop_sunset() {
    if is_running; then
        pkill -x hyprsunset >/dev/null 2>&1 || true
        notify "rgb(939293)" "Night Light: OFF"
    fi
}

ACTION="${1:-status}"
case "$ACTION" in
    on|enable)
        start_sunset "$(current_temp)"
        ;;
    off|disable)
        stop_sunset
        ;;
    toggle)
        if is_running; then
            stop_sunset
        else
            start_sunset "$(current_temp)"
        fi
        ;;
    step)
        cur=$(current_temp)
        case "$cur" in
            4500) nxt=4000 ;;
            4000) nxt=3400 ;;
            *)    nxt=4500 ;;
        esac
        start_sunset "$nxt"
        ;;
    status)
        if is_running; then
            echo "on $(current_temp)"
        else
            echo "off $(current_temp)"
        fi
        ;;
    *)
        echo "Usage: $0 <toggle|on|off|step|status>" >&2
        exit 2
        ;;
esac
