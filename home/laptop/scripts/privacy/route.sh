#!/usr/bin/env bash
# Which way this laptop's traffic goes out, and who answers its lookups.
# What each one does: modules/laptop/networking/dns-proxy/default.nix. Who sees what: who_knows.py.
#
#   route.sh direct|rig|warp|mullvad|tor
#   route.sh toggle-rig          through the rig, or straight out when it already is
#   route.sh dns doh|network     Cloudflare, encrypted, or whatever this network hands out
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

usage() { sed -n '2,/^export/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 2; }
start() { for unit in "$@"; do sudo -n systemctl start "$unit.service" || return 1; done; }
say() { hyprctl notify "$1" 3500 "$2" "$3" >/dev/null 2>&1; }

want="${1:-}"
if [ "$want" = toggle-rig ]; then
    want=rig
    [ -n "$(tailscale status --json | jq -r '.ExitNodeStatus.ID // empty')" ] && want=direct
fi

case "$want ${2:-}" in
    "direct ")     units=(exit-node-off dns-proxy-direct) ;;
    "rig ")        units=(exit-node-rig) ;;
    "warp " | "mullvad " | "tor ") units=("dns-proxy-$want") ;;
    "dns doh")     units=(dns-proxy-direct) ;;
    "dns network") units=(dns-proxy-off) ;;
    *) usage ;;
esac

if start "${units[@]}"; then
    say 1 "rgb(a9dc76)" "$(python3 "$(dirname "$0")/who_knows.py" json | jq -r .view.headline)"
else
    say 3 "rgb(ff6188)" "Couldn't switch to $want. Why: journalctl -u ${units[-1]}"
fi
pkill -x -RTMIN+11 '(\.waybar-wrapped|waybar)' 2>/dev/null || true
