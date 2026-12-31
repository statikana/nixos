#!/usr/bin/env python3
"""The rig from the laptop: for the bar's pill and the flyout's Rig tab.

    rig.py waybar             the pill, as Waybar wants it
    rig.py set NAME VALUE     changes a setting, and says how it went

What the settings are and what they do is the rig's own `rig-config` (modules/rig/settings). It runs there
as root, over Tailscale SSH: the same way `reb-rig` deploys.
"""

import json
import os
import subprocess
import sys

RUNTIME = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
# One connection for all of them, open for a while after the last: the first takes a second, the rest don't.
SSH = [
    *("ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=4", "-o", "ControlMaster=auto"),
    *("-o", f"ControlPath={RUNTIME}/rig-ssh-%C", "-o", "ControlPersist=90", "root@rig"),
]
LOGIN = ["kitty", "--class", "rig-vpn", "--hold", "ssh", "-t", "root@rig", "rig-vpn login"]
HOT_CPU, HOT_GPU, FULL_DISK = 88, 80, 95


def on_rig(command: str, timeout: float) -> tuple[str, str]:
    """(what it said, what went wrong)"""
    try:
        done = subprocess.run([*SSH, command], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=timeout, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return "", "rig: no answer"
    if done.returncode:
        lines = (done.stderr or done.stdout).strip().splitlines()
        return "", lines[-1] if lines else "rig: failed"
    return done.stdout.strip(), ""


def ask() -> dict | None:
    out, _wrong = on_rig("rig-config json", 8)
    try:
        return json.loads(out)
    except ValueError:
        return None


def change(name: str, value: str) -> str:
    """What went wrong, or "". Changing the VPN waits until it's seen to work, so this can take a while."""
    return on_rig(f"rig-config set {name} {value}", 90)[1]


def do(what: str) -> str:
    return on_rig(f"rig-config do {what}", 20)[1]


def up_for(seconds: int) -> str:
    days, hours = seconds // 86400, seconds % 86400 // 3600
    return f"{days}d {hours}h" if days else f"{hours}h {seconds % 3600 // 60}m"


def vpn_line(vpn: dict) -> str:
    if not vpn.get("ready"):
        return "not enrolled"
    if vpn["mode"] == "off":
        return "off"
    answered = vpn.get("answered")
    return f"{vpn['server']} · " + ("no handshake" if answered is None else f"handshake {answered} s ago")


def troubles(state: dict) -> list[str]:
    h, vpn = state["health"], state["vpn"]
    found = [f"{unit} failed" for unit in h["failed"]]
    if (h["cpu_c"] or 0) >= HOT_CPU:
        found.append(f"CPU {h['cpu_c']} °C")
    if (h["gpu_c"] or 0) >= HOT_GPU:
        found.append(f"GPU {h['gpu_c']} °C")
    found += [f"{name} disk {used}%" for name, used in h["disks"] if used >= FULL_DISK]
    if vpn.get("mode", "off") != "off" and (vpn.get("answered") is None or vpn["answered"] > 200):
        found.append("VPN: no handshake")
    return found


def pill(state: dict | None) -> dict:
    if state is None:
        return {"text": "󰒋", "class": "offline", "tooltip": "<b>rig</b>  offline"}
    h, wrong = state["health"], troubles(state)
    rows = [
        f"<b>rig</b>  up {up_for(h['up_s'])}",
        f"CPU  {h['cpu_c']} °C · load {h['load']}",
        f"GPU  {h['gpu_c']} °C · {h['gpu_w']} W",
        f"VPN  {vpn_line(state['vpn'])}",
        *(f"<span foreground='#fc9867'>{t}</span>" for t in wrong),
        "<span foreground='#727072'>Click: settings  ·  Right-click: ssh rig</span>",
    ]
    return {"text": "󰒋 !" if wrong else "󰒋", "class": "warn" if wrong else "online", "tooltip": "\n".join(rows)}


if __name__ == "__main__":
    if sys.argv[1:] == ["waybar"]:
        print(json.dumps(pill(ask()), ensure_ascii=False))
    elif len(sys.argv) == 4 and sys.argv[1] == "set":
        sys.exit(change(*sys.argv[2:]) or 0)
    else:
        sys.exit(__doc__)
