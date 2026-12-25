"""Write the rig's health to /run/rig-status/status.json for peckhamr.com's /status page.

Run as root every 30 s by rig-status.timer (modules/rig/status/status.nix): the site's own sandbox can't
see the GPU or other services. The page reads this file (src/lib/server/status/status.ts in the site repo).
"""

from __future__ import annotations

import glob
import json
import os
import shutil
import socket
import subprocess
import time

OUT = os.environ.get("RIG_STATUS_FILE", "/run/rig-status/status.json")
HEALTH = os.path.join(os.path.dirname(OUT), "health.json")  # asked for less often, see drives()
HEALTH_EVERY = 1800
ENERGY = os.path.join(os.path.dirname(OUT), "energy.json")  # the processor's energy counter, last time
SPEED = os.path.join(os.path.dirname(OUT), "speed.json")  # the last speed test (rig_speed.py)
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


def cpu_watts() -> float | None:
    """The processor's average draw since the last run, from its own energy counter (RAPL)."""
    base = "/sys/class/powercap/intel-rapl:0"  # AMD's too
    try:
        with open(f"{base}/energy_uj") as f:
            now = {"at": time.time(), "uj": int(f.read())}
        with open(f"{base}/max_energy_range_uj") as f:
            wrap = int(f.read())
    except (OSError, ValueError):
        return None
    try:
        with open(ENERGY) as f:
            old = json.load(f)
    except (OSError, ValueError):
        old = None
    with open(ENERGY + ".tmp", "w") as f:
        json.dump(now, f)
    os.replace(ENERGY + ".tmp", ENERGY)
    if not old or not 5 < now["at"] - old["at"] < 600:
        return None
    return round(((now["uj"] - old["uj"]) % wrap) / 1e6 / (now["at"] - old["at"]), 1)


def last_speed() -> dict | None:
    try:
        with open(SPEED) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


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


def sensors() -> dict:
    """The hottest reading of the processor and the NVMe disk, in whole degrees."""
    chips = {"k10temp": "cpu", "nvme": "nvme"}
    out: dict = {"cpu": None, "nvme": None}
    for name_file in glob.glob("/sys/class/hwmon/hwmon*/name"):
        try:
            with open(name_file) as f:
                key = chips.get(f.read().strip())
            if not key:
                continue
            for path in glob.glob(os.path.join(os.path.dirname(name_file), "temp*_input")):
                with open(path) as f:
                    out[key] = max(out[key] or 0, round(int(f.read()) / 1000))
        except (OSError, ValueError):
            continue
    return out


def failed_units() -> list[str]:
    lines = run("systemctl", "list-units", "--state=failed", "--plain", "--no-legend", "--full").splitlines()
    return [line.split()[0].removesuffix(".service") for line in lines if line.strip()]


def smart(dev: str) -> dict | None:
    """What smartctl knows about a drive, or None (asleep: it isn't woken for this)."""
    try:
        d = json.loads(run("smartctl", "-n", "standby", "-H", "-A", "-j", dev))
    except ValueError:
        return None
    return d if "smart_status" in d else None


def smart_faults(d: dict) -> list[str]:
    bad = []
    if not d["smart_status"].get("passed", True):
        bad.append("the drive says it is failing")
    nv = d.get("nvme_smart_health_information_log")
    if nv:
        # Bit 1 of the warning is heat, which the temperature alert covers.
        if nv.get("critical_warning", 0) & ~2:
            bad.append("the drive raised a warning")
        if nv.get("media_errors", 0):
            bad.append(f"{nv['media_errors']} read or write errors")
        if nv.get("percentage_used", 0) >= 90:
            bad.append(f"{nv['percentage_used']}% worn out")
    names = {5: "replaced sectors", 187: "read errors", 197: "sectors it can't read", 198: "lost sectors"}
    for a in d.get("ata_smart_attributes", {}).get("table", []):
        if a["id"] in names and a["raw"]["value"]:
            bad.append(f"{a['raw']['value']} {names[a['id']]}")
    return bad


def btrfs_errors(mount: str) -> int:
    return sum(int(line.split()[-1]) for line in run("btrfs", "device", "stats", mount).splitlines() if line.split()[-1].isdigit())


def drives() -> dict:
    """Drive health, asked for every half hour: {"at", "hdd_temp", "drives": [{name, ok, detail}]}."""
    try:
        with open(HEALTH) as f:
            old = json.load(f)
        if time.time() - old["at"] < HEALTH_EVERY:
            return old
    except (OSError, ValueError, KeyError):
        old = {}
    before = {d["name"]: d for d in old.get("drives", [])}
    new = {"at": time.time(), "hdd_temp": None, "drives": []}
    # name=device=mount
    for name, dev, mount in (d.split("=") for d in os.environ.get("RIG_STATUS_DRIVES", "").split(";") if d):
        info = smart(dev)
        if info is None:
            if name in before:
                new["drives"].append(before[name])
            continue
        faults = smart_faults(info)
        errors = btrfs_errors(mount)
        if errors:
            faults.append(f"{errors} file system errors")
        if "ata_smart_attributes" in info:
            new["hdd_temp"] = info.get("temperature", {}).get("current")
        new["drives"].append({"name": name, "ok": not faults, "detail": ", ".join(faults)})
    with open(HEALTH + ".tmp", "w") as f:
        json.dump(new, f)
    os.replace(HEALTH + ".tmp", HEALTH)
    return new


def gpu_held() -> dict | None:
    """Who has the GPU to themselves: a game, or a reservation (rig_gpu.py)."""
    try:
        with open("/run/rig-gpu/held") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def site_update() -> dict | None:
    """What the site's updater did last (peckhamr_deploy.py)."""
    try:
        with open("/var/lib/peckhamr-deploy/state.json") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def main() -> None:
    with open("/proc/uptime") as f:
        uptime = float(f.read().split()[0])
    health = drives()
    status = {
        "updated_at": int(time.time() * 1000),
        "hostname": socket.gethostname(),
        "uptime_s": int(uptime),
        "load": [round(x, 2) for x in os.getloadavg()],
        "mem": mem(),
        "gpu": gpu(),
        "cpu_w": cpu_watts(),
        "speed": last_speed(),
        "disks": disks(),
        "gpu_held": gpu_held(),
        "services": services(),
        "temps": {**sensors(), "hdd": health["hdd_temp"]},
        "failed_units": failed_units(),
        "site_update": site_update(),
        "disk_health": health["drives"],
    }
    tmp = OUT + ".tmp"
    with open(tmp, "w") as f:
        json.dump(status, f)
    os.chmod(tmp, 0o644)
    os.replace(tmp, OUT)


if __name__ == "__main__":
    main()
