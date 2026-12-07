#!/usr/bin/env bash
# Toggle ThinkPad BAT0 charge threshold (Conservation 75/85% vs Full 95/100%)
# Uses NOPASSWD systemd oneshots declared in modules/services.nix & modules/security.nix.
# Usage: charge-cap.sh <conservation|full|status>

set -uo pipefail
export PATH="/run/wrappers/bin:/home/ryan/.nix-profile/bin:/etc/profiles/per-user/ryan/bin:/run/current-system/sw/bin:${PATH:-}"

END_FILE="/sys/class/power_supply/BAT0/charge_control_end_threshold"

notify() {
    local color="$1"
    local msg="$2"
    command -v hyprctl >/dev/null 2>&1 || return 0
    [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
    hyprctl notify 1 2500 "$color" "$msg" >/dev/null 2>&1 || true
}

ACTION="${1:-status}"
case "$ACTION" in
    conservation|85|cap)
        if sudo -n /run/current-system/sw/bin/systemctl start charge-cap-conservation.service 2>/dev/null; then
            notify "rgb(a9dc76)" "Battery Cap: 85% Conservation (75–85%)"
        else
            notify "rgb(fc9867)" "Battery Cap: Run nixos-rebuild to enable 85%/100% unit"
            exit 1
        fi
        ;;
    full|100)
        if sudo -n /run/current-system/sw/bin/systemctl start charge-cap-full.service 2>/dev/null; then
            notify "rgb(ffd866)" "Battery Cap: 100% Full Charge enabled"
        else
            notify "rgb(fc9867)" "Battery Cap: Run nixos-rebuild to enable 85%/100% unit"
            exit 1
        fi
        ;;
    status)
        end_val=$(cat "$END_FILE" 2>/dev/null || echo 100)
        if [ "$end_val" -lt 95 ] 2>/dev/null; then
            echo "conservation"
        else
            echo "full"
        fi
        ;;
    *)
        echo "Usage: $0 <conservation|full|status>" >&2
        exit 2
        ;;
esac
