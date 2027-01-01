#!/usr/bin/env bash
# Which way this laptop's traffic goes out, who answers its lookups, and the least that gets out.
# What each one does: modules/laptop/networking, dns-proxy and egress-lock. Who sees what: who_knows.py.
#
#   route.sh direct|rig|warp|mullvad|tor
#   route.sh toggle-rig          through the rig, or straight out when it already is
#   route.sh dns doh|network     Cloudflare, encrypted, or whatever this network hands out
#   route.sh lock off|tls|tunnel|mullvad|tor
#                                nothing weaker gets out. Switches too, if what's on is weaker
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

usage() { sed -n '2,/^export/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 2; }
start() { for unit in "$@"; do sudo -n systemctl start "$unit.service" || return 1; done; }
say() { hyprctl notify "$1" 3500 "$2" "$3" >/dev/null 2>&1; }
who_knows() { python3 "$(dirname "$0")/who_knows.py" "$@"; }

# The kernel would reject it anyway. This leaves what works alone.
must_fit() { why=$(who_knows fits "$1" 2>&1) || { say 3 "rgb(ff6188)" "$why"; echo "$why" >&2; exit 1; }; }

units_for() {
    case "$1 ${2:-}" in
        "direct ")     units+=(exit-node-off dns-proxy-direct) ;;
        "rig ")        units+=(exit-node-rig) ;;
        "warp " | "mullvad " | "tor ") units+=("dns-proxy-$1") ;;
        "dns doh")     units+=(dns-proxy-direct) ;;
        "dns network") units+=(dns-proxy-off) ;;
        *) usage ;;
    esac
}

want="${1:-}"
if [ "$want" = toggle-rig ]; then
    want=rig
    [ -n "$(tailscale status --json | jq -r '.ExitNodeStatus.ID // empty')" ] && want=direct
fi

units=()
case "$want ${2:-}" in
    "lock off" | "lock tls" | "lock tunnel" | "lock mullvad" | "lock tor")
        # Locked first, so nothing gets out while it switches
        units=("egress-lock@$2")
        better=$(who_knows better "$2")
        # shellcheck disable=SC2086
        [ -z "$better" ] || units_for $better ;;
    "dns network") must_fit dhcp; units_for dns network ;;
    dns\ *) units_for "$@" ;;
    *) units_for "$want" "${@:2}"; must_fit "$want" ;;
esac

if start "${units[@]}"; then
    say 1 "rgb(a9dc76)" "$(who_knows json | jq -r .view.headline)"
else
    say 3 "rgb(ff6188)" "Couldn't switch to $*. Why: journalctl -u ${units[-1]}"
fi
pkill -x -RTMIN+11 '(\.waybar-wrapped|waybar)' 2>/dev/null || true
