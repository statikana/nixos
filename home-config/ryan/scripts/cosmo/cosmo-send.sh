#!/usr/bin/env bash
# Instant Laptop -> Phone push via peckhamr.com/cosmo/ (using Auto Suite cosmo_bridge.py).
# Usage: cosmo-send.sh <clipboard|screenshot>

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

PYTHON="/home/ryan/Documents/auto/lecture/.venv/bin/python"
BRIDGE="/home/ryan/Documents/auto/icloud-notes/cosmo_bridge.py"

notify() {
    local color="$1"
    local msg="$2"
    if command -v notify-send >/dev/null 2>&1 && pgrep -x mako >/dev/null 2>&1; then
        notify-send "Cosmo" "$msg" >/dev/null 2>&1 || true
    fi
    command -v hyprctl >/dev/null 2>&1 || return 0
    [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
    hyprctl notify 1 2800 "$color" "$msg" >/dev/null 2>&1 || true
}

ACTION="${1:-clipboard}"
case "$ACTION" in
    clipboard)
        clip=$(wl-paste --no-newline 2>/dev/null || true)
        if [ -z "$clip" ]; then
            notify "rgb(fc9867)" "Cosmo: Wayland clipboard is empty"
            exit 1
        fi
        "$PYTHON" -c '
import sys
sys.path.insert(0, "/home/ryan/Documents/auto/icloud-notes")
from cosmo_bridge import push_clipboard_to_cosmo
res = push_clipboard_to_cosmo(sys.argv[1])
if not res.get("ok"):
    raise SystemExit(1)
' "$clip" && notify "rgb(a9dc76)" "Cosmo: Sent clipboard (${#clip} chars) to phone" || notify "rgb(ff6188)" "Cosmo: Failed to push clipboard"
        ;;
    screenshot)
        tmp="/tmp/cosmo_snip_$(date +%Y%m%d_%H%M%S).png"
        trap 'rm -f "$tmp"' EXIT
        if command -v grim >/dev/null 2>&1 && command -v slurp >/dev/null 2>&1; then
            geom=$(slurp 2>/dev/null || true)
            [ -n "$geom" ] || exit 0
            grim -g "$geom" "$tmp"
        elif command -v hyprshot >/dev/null 2>&1; then
            hyprshot -m region -o /tmp -f "$(basename "$tmp")" --silent
        else
            notify "rgb(ff6188)" "Cosmo: No screenshot tool available"
            exit 1
        fi
        [ -s "$tmp" ] || exit 0
        "$PYTHON" -c '
import sys
from pathlib import Path
sys.path.insert(0, "/home/ryan/Documents/auto/icloud-notes")
from cosmo_bridge import push_file_to_cosmo
res = push_file_to_cosmo(Path(sys.argv[1]), note_text="Screenshot from ryan-nixos")
if not res.get("ok"):
    raise SystemExit(1)
' "$tmp" && notify "rgb(a9dc76)" "Cosmo: Sent screenshot to phone" || notify "rgb(ff6188)" "Cosmo: Failed to upload screenshot"
        ;;
    *)
        echo "Usage: $0 <clipboard|screenshot>" >&2
        exit 2
        ;;
esac
