#!/usr/bin/env bash
# Which way this laptop's traffic goes out, who answers its lookups, and the least that gets out.
# What each one does: modules/laptop/networking, dns-proxy and egress-lock. What a lock refuses or
# brings along: plan() in who_knows.py.
#
#   route.sh direct|rig|warp
#   route.sh toggle-rig          through the rig, or straight out when it already is
#   route.sh tor on|off          on top of that
#   route.sh tor-daemon start|stop
#                                only Tor itself, for Tor Browser (tor-browser.sh)
#   route.sh dns doh|network     Cloudflare, encrypted, or whatever this network hands out
#   route.sh lock off|tls|tunnel|mullvad|tor
#                                nothing weaker gets out
#   route.sh tor-lock on|off     Tor connects only inside WARP, or the rig and Mullvad
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

usage() { sed -n '2,/^export/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 2; }
# One at a time: that's what sudo allows without a password.
start() { for unit in "$@"; do sudo -n systemctl start "$unit.service" || { failed=$unit; return 1; }; done; }
say() { hyprctl notify "$1" 3500 "$2" "$3" >/dev/null 2>&1; }
who_knows() { python3 "$(dirname "$0")/who_knows.py" "$@"; }

plan=$(who_knows plan "$@" 2>&1)
case $? in
    0) ;;
    1) say 3 "rgb(ff6188)" "$plan"; echo "$plan" >&2; exit 1 ;;
    *) usage ;;
esac

units=()
while read -r step; do
    case "$step" in
        direct)         units+=(exit-node-off warp-off) ;;
        rig)            units+=(warp-off exit-node-rig) ;;
        warp)           units+=(exit-node-off warp-on) ;;
        "tor-daemon start") units+=(tor) ;;
        "tor-daemon stop") units+=(tor-daemon-off) ;;
        "tor "*)        units+=("tor-${step#tor }") ;;
        "dns doh")      units+=(dns-proxy-direct) ;;
        "dns network")  units+=(dns-proxy-off) ;;
        "lock "*)       units+=("egress-lock@${step#lock }") ;;
        "tor-lock on")  units+=(tor-lock@tunneled) ;;
        "tor-lock off") units+=(tor-lock@any) ;;
    esac
done <<<"$plan"

if start "${units[@]}"; then
    [ "$1" = tor-daemon ] || say 1 "rgb(a9dc76)" "$(who_knows json | jq -r .view.headline)"
    status=0
else
    say 3 "rgb(ff6188)" "Couldn't switch: $*. Why: journalctl -u $failed"
    status=1
fi
pkill -x -RTMIN+11 '(\.waybar-wrapped|waybar)' 2>/dev/null
exit $status
