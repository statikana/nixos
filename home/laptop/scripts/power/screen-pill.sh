#!/usr/bin/env bash
# The bar's lid and screen pill: quiet while the laptop sleeps as usual, lit while something keeps it
# awake. Refreshed at once through RTMIN+12, from lid-inhibit.sh and screen-awake.sh.

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR}/bus}"

mapfile -t states < <(systemctl --user is-active waybar-lid-inhibit.service waybar-screen-awake.service 2>/dev/null || true)

screen="Dims and locks when idle"
lid="Closing the lid suspends"
[ "${states[1]:-}" = "active" ] && screen="Stays on"
[ "${states[0]:-}" = "active" ] && lid="Keeps running with the lid closed"

case "${states[0]:-} ${states[1]:-}" in
    "active active") icon="󰈈 󰌢" cls="both" ;;
    "active "*)      icon="󰌢" cls="lid" ;;
    *" active")      icon="󰈈" cls="screen" ;;
    *)               icon="󰾪" cls="normal" ;;
esac

tt="<b>Screen</b>  ${screen}\n<b>Lid</b>     ${lid}\n"
tt+="<span foreground='#727072'>Click: change  ·  Right-click: back to normal</span>"
printf '{"text":"%s","class":"%s","tooltip":"%s"}\n' "$icon" "$cls" "$tt"
