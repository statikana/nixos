#!/usr/bin/env bash
# Restore normal lid-close suspend AND screen auto-dim/lock, then signal Waybar RTMIN+12.
set -uo pipefail
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR}/bus}"

bash /home/ryan/nixos/home/laptop/scripts/power/lid-inhibit.sh suspend >/dev/null 2>&1 || true
bash /home/ryan/nixos/home/laptop/scripts/power/screen-awake.sh auto >/dev/null 2>&1 || true
# Also bring hypridle back if it was stopped by hand.
systemctl --user start hypridle.service >/dev/null 2>&1 || true
pkill -x -RTMIN+12 '(\.waybar-wrapped|waybar)' 2>/dev/null || true

if command -v hyprctl >/dev/null 2>&1 && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    hyprctl notify 1 2200 "rgb(a9dc76)" "Sleep & Lid behavior restored to normal" >/dev/null 2>&1 || true
fi
