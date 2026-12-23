"""Write the rig's health to /run/rig-status/status.json for peckhamr.com's /status page.

Run as root every 30 s by rig-status.timer (modules/rig/status.nix): the site's own sandbox can't
see the GPU or other services. The page reads this file (src/lib/server/status.ts in the site repo).
"""

from __future__ import annotations

import json
import os
import shutil
import socket
import subprocess
import time

OUT = os.environ.get("RIG_STATUS_FILE", "/run/rig-status/status.json")
SERVICES = os.environ.get("RIG_STATUS_SERVICES", "").split()
DISKS = os.environ.get("RIG_STATUS_DISKS", "/").split()


def run(*cmd: str) -> str:
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def gpu() -> dict | None:
    line = run(
        "nvidia-smi",
        "--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw",
        "--format=csv,noheader,nounits",
    ).splitlines()
    if not line:
        return None
    parts = [p.strip() for p in line[0].split(",")]
    if len(parts) < 6:
        return None

    def num(s: str) -> float:
        try:
            return float(s)
        except ValueError:
            return 0.0

    return {
        "name": parts[0],
        "util": int(num(parts[1])),
        "mem_used_mb": int(num(parts[2])),
        "mem_total_mb": int(num(parts[3])),
        "temp_c": int(num(parts[4])),
        "power_w": num(parts[5]),
    }


def mem() -> dict:
    info = {}
    with open("/proc/meminfo") as f:
        for line in f:
            key, _, rest = line.partition(":")
            info[key] = int(rest.split()[0]) * 1024
    return {"total": info.get("MemTotal", 0), "available": info.get("MemAvailable", 0)}


def disks() -> list[dict]:
    out = []
    for mount in DISKS:
        try:
            u = shutil.disk_usage(mount)
        except OSError:
            continue
        out.append({"mount": mount, "size": u.total, "used": u.used, "avail": u.free})
    return out


def services() -> dict:
    if not SERVICES:
        return {}
    states = run("systemctl", "is-active", *SERVICES).splitlines()
    return dict(zip(SERVICES, states + ["unknown"] * (len(SERVICES) - len(states))))


def main() -> None:
    with open("/proc/uptime") as f:
        uptime = float(f.read().split()[0])
    status = {
        "updated_at": int(time.time() * 1000),
        "hostname": socket.gethostname(),
        "uptime_s": int(uptime),
        "load": [round(x, 2) for x in os.getloadavg()],
        "mem": mem(),
        "gpu": gpu(),
        "disks": disks(),
        "streaming": os.path.exists("/run/rig-stream/active"),
        "services": services(),
    }
    tmp = OUT + ".tmp"
    with open(tmp, "w") as f:
        json.dump(status, f)
    os.chmod(tmp, 0o644)
    os.replace(tmp, OUT)


if __name__ == "__main__":
    main()
