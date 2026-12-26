#!/usr/bin/env bash
# Conditional Waybar indicator shown ONLY when Lid Close or Screen Idle inhibit is active.
# Refreshed immediately via RTMIN+12 from lid-inhibit.sh and waybar-flyout.py.

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR}/bus}"

mapfile -t states < <(systemctl --user is-active waybar-lid-inhibit.service waybar-screen-awake.service 2>/dev/null || true)
lid_keep=0
screen_awake=0
[ "${states[0]:-}" = "active" ] && lid_keep=1
[ "${states[1]:-}" = "active" ] && screen_awake=1

if [ "$lid_keep" -eq 0 ] && [ "$screen_awake" -eq 0 ]; then
    printf '{"text":"","class":"hidden","tooltip":""}\n'
    exit 0
fi

if [ "$lid_keep" -eq 1 ] && [ "$screen_awake" -eq 1 ]; then
    icon="󰈈 󰌢"
    cls="both"
    detail="Screen staying awake  ·  Lid close will NOT suspend"
elif [ "$lid_keep" -eq 1 ]; then
    icon="󰌢"
    cls="lid"
    detail="Lid close inhibited (laptop stays running when closed)"
else
    icon="󰈈"
    cls="screen"
    detail="Screen staying awake (hypridle auto-dim/lock paused)"
fi

tt="<span foreground='#ffd866' weight='bold'>Sleep Inhibit Active</span>\n"
tt+="<span foreground='#e2e1de'>${detail}</span>\n"
tt+="<span foreground='#939293'>Left-click: Power Flyout  ·  Right-click: Restore normal sleep</span>"

printf '{"text":"%s","class":"%s","tooltip":"%s"}\n' "$icon" "$cls" "$tt"
