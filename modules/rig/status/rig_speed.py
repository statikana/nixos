"""How fast the rig's internet is, now and then, for peckhamr.com/status.

Run every few hours by rig-speed.timer (modules/rig/status/status.nix), not while a game streams: the test
would stutter it, and the game would spoil the test. Uses Cloudflare's public speed test servers
(speed.cloudflare.com) and sends nothing but zeros. Writes /run/rig-status/speed.json, which
rig_status.py passes on; the site keeps the history.
"""

from __future__ import annotations

import json
import os
import statistics
import subprocess
import sys
import tempfile
import time

OUT = "/run/rig-status/speed.json"
HOST = "https://speed.cloudflare.com"
STREAMS = 4


def curl(*args: str, fmt: str) -> str:
    return subprocess.run(["curl", "-sS", "--max-time", "60", "-o", "/dev/null", "-w", fmt, *args], capture_output=True, text=True).stdout


def latency() -> tuple[float, float]:
    """Milliseconds from asking to the first byte, once connected: the middle of ten, and how much they vary."""
    out = curl(*[f"{HOST}/__down?bytes=0"] * 10, fmt="%{time_appconnect} %{time_pretransfer} %{time_starttransfer}\n")
    ms = []
    for line in out.splitlines():
        try:
            _, pre, first = (float(x) for x in line.split())
        except ValueError:
            continue
        ms.append((first - pre) * 1000)
    ms = ms[1:] or ms  # the first one also opens the connection
    if not ms:
        return 0.0, 0.0
    return round(statistics.median(ms), 1), round(statistics.median(abs(a - b) for a, b in zip(ms, ms[1:])) if len(ms) > 1 else 0, 1)


def together(commands: list[list[str]]) -> float:
    """Megabits a second of several transfers at once."""
    started = time.monotonic()
    running = [subprocess.Popen(c, stdout=subprocess.PIPE, text=True) for c in commands]
    total = 0.0
    for p in running:
        out = p.communicate()[0]
        total += float(out or 0)
    return round(total * 8 / 1e6 / max(0.001, time.monotonic() - started), 1)


def down(bytes_each: int) -> float:
    return together([["curl", "-sS", "--max-time", "60", "-o", "/dev/null", "-w", "%{size_download}", f"{HOST}/__down?bytes={bytes_each}"]] * STREAMS)


def up(bytes_each: int) -> float:
    with tempfile.NamedTemporaryFile() as f:
        f.truncate(bytes_each)
        return together([["curl", "-sS", "--max-time", "60", "-o", "/dev/null", "-w", "%{size_upload}", "-X", "POST", "--data-binary", f"@{f.name}", f"{HOST}/__up"]] * STREAMS)


def peers() -> list[dict]:
    """The other Tailscale devices, and whether they're reached directly or through a relay."""
    try:
        d = json.loads(subprocess.run(["tailscale", "status", "--json"], capture_output=True, text=True, timeout=20).stdout)
    except (ValueError, OSError, subprocess.SubprocessError):
        return []
    return [
        {"name": (p.get("DNSName") or p.get("HostName") or "").split(".")[0], "online": bool(p.get("Online")), "direct": bool(p.get("CurAddr")), "relay": p.get("Relay", "")}
        for p in (d.get("Peer") or {}).values()
        if p.get("OS")
    ]


def main() -> None:
    if os.path.exists("/run/rig-gpu/game"):
        print("a game is streaming; not now")
        return
    ping, jitter = latency()
    # A small test first, to size the real one: about four seconds. It starts slow, so it reads low
    # (hence the 3). One download can't be 100 MB: the server says no.
    quick = down(5_000_000)
    each = int(max(10_000_000, min(60_000_000, 3 * quick / 8 * 1e6 * 4 / STREAMS)))
    result = {"at": int(time.time() * 1000), "down_mbps": down(each), "up_mbps": up(min(each, 50_000_000)), "ping_ms": ping, "jitter_ms": jitter, "peers": peers()}
    if not result["down_mbps"]:
        sys.exit("the speed test didn't get through")
    with open(OUT + ".tmp", "w") as f:
        json.dump(result, f)
    os.chmod(OUT + ".tmp", 0o644)
    os.replace(OUT + ".tmp", OUT)
    print(json.dumps(result))


if __name__ == "__main__":
    main()
