#!/usr/bin/env bash
# Toggle Mako Do-Not-Disturb mode with Monokai Pro toast feedback.

set -uo pipefail
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && [ -d "$XDG_RUNTIME_DIR/hypr" ]; then
    export HYPRLAND_INSTANCE_SIGNATURE="$(ls -1 "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -n 1 || true)"
fi

if ! command -v makoctl >/dev/null 2>&1 || ! pgrep -x mako >/dev/null 2>&1; then
    hyprctl notify 1 2500 "rgb(fc9867)" "Do Not Disturb: run nixos-rebuild to enable mako" >/dev/null 2>&1 || true
    exit 0
fi

makoctl mode -t do-not-disturb >/dev/null 2>&1 || true
if makoctl mode 2>/dev/null | grep -qx "do-not-disturb"; then
    hyprctl notify 1 2200 "rgb(fc9867)" "Notifications: Do Not Disturb ON" >/dev/null 2>&1 || true
else
    hyprctl notify 1 2200 "rgb(a9dc76)" "Notifications: Do Not Disturb OFF" >/dev/null 2>&1 || true
fi
