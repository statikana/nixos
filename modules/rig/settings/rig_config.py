"""The rig's settings that change while it runs, in one place. The Rig tab in the laptop's bar is this.

    rig-config                     what there is, and how it's set
    rig-config set gpu-watts 350   one of the values `rig-config` shows
    rig-config do reboot|windows   restart, or restart into Windows (the restart after that is NixOS again)
    rig-config json                the same as the first, and how the machine is doing

What's set stays set after a restart: /var/lib/rig-config/settings.json, put back by rig-config.service.
What was never set is left as the system has it. The VPN keeps its own (rig-vpn), and so does the GPU's
reservation (gpu), which ends by itself.

A service that's off has a file in /var/lib/rig-config/off, and its unit doesn't start while that's there
(default.nix). So a rebuild or a restart doesn't turn it on again.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import time
from pathlib import Path

STATE = Path(os.environ.get("RIG_CONFIG_STATE", "/var/lib/rig-config"))
SETTINGS, OFF = STATE / "settings.json", STATE / "off"
BOOST = Path("/sys/devices/system/cpu/cpufreq/boost")


def sh(*cmd: str, check: bool = False) -> str:
    try:
        done = subprocess.run(cmd, capture_output=True, text=True, timeout=90, check=False)
    except (OSError, subprocess.TimeoutExpired) as e:
        if check:
            raise SystemExit(f"rig-config: {e}") from None
        return ""
    if check and done.returncode:
        raise SystemExit((done.stderr or done.stdout).strip() or f"rig-config: {' '.join(cmd)} failed")
    return done.stdout.strip()


def read_json(path: Path) -> dict:
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return {}


def number(text: str) -> int | None:
    found = re.match(r"\s*(\d+)", text or "")
    return int(found[1]) if found else None


# ---- one class for each kind of setting: what it is, what it can be, and how to put it in place ----


class Setting:
    keep = True  # in settings.json, and put back at the start

    def __init__(self, name: str, about: str, values: tuple[str, ...]):
        self.name, self.about, self.values = name, about, values


class GpuWatts(Setting):
    def get(self) -> str:
        return str(number(sh("nvidia-smi", "--query-gpu=power.limit", "--format=csv,noheader,nounits")) or "")

    def put(self, value: str) -> None:
        sh("nvidia-smi", "-pl", value, check=True)


class Boost(Setting):
    def get(self) -> str:
        return "on" if BOOST.read_text().strip() == "1" else "off"

    def put(self, value: str) -> None:
        BOOST.write_text("1" if value == "on" else "0")


class DevCores(Setting):
    """Read every few seconds by dev-limits (dev/dev.nix), which takes less when it's hot or a game runs."""

    def get(self) -> str:
        return str(read_json(SETTINGS).get(self.name, "10"))

    def put(self, value: str) -> None:
        (STATE / "dev-cores").write_text(value)


class Service(Setting):
    def __init__(self, name: str, about: str, unit: str):
        super().__init__(name, about, ("on", "off"))
        self.unit = unit

    def get(self) -> str:
        return "off" if (OFF / self.unit).exists() else "on"

    def put(self, value: str) -> None:
        OFF.mkdir(parents=True, exist_ok=True)
        if value == "off":
            (OFF / self.unit).touch()
            sh("systemctl", "stop", f"{self.unit}.service", check=True)
        else:
            (OFF / self.unit).unlink(missing_ok=True)
            sh("systemctl", "start", f"{self.unit}.service", check=True)


class GpuFor(Setting):
    keep = False

    def get(self) -> str:
        return {"game": "game", "reservation": "reserved"}.get(read_json(Path("/run/rig-gpu/held")).get("by"), "shared")

    def put(self, value: str) -> None:
        sh("gpu", *(("reserve", "3h", "from the bar") if value == "reserved" else ("release",)), check=True)


class Vpn(Setting):
    keep = False

    def __init__(self, name: str, about: str, values: tuple[str, ...], field: str):
        super().__init__(name, about, values)
        self.field = field

    def get(self) -> str:
        value = vpn().get(self.field, "")
        return {True: "on", False: "off"}.get(value, value)

    def put(self, value: str) -> None:
        sh("rig-vpn", self.name.removeprefix("vpn-"), value, check=True)


def vpn() -> dict:
    try:
        return json.loads(sh("rig-vpn", "json") or "{}")
    except ValueError:
        return {}


SETTINGS_THERE_ARE = [
    Vpn("vpn-mode", "What goes out through Mullvad", ("off", "torrents", "all"), "mode"),
    Vpn("vpn-city", "Where that comes out (more: rig-vpn city)", ("us-chi", "us-det", "ca-tor", "us-nyc", "ch-zrh"), "city"),
    Vpn("vpn-exit-node", "Exit-node traffic from phones and laptops goes through Mullvad too", ("on", "off"), "exit_node"),
    GpuWatts("gpu-watts", "Power limit of the 4090. 350 costs a few percent of speed, and is much quieter", ("450", "350", "250")),
    GpuFor("gpu-for", "Reserved: three hours without local AI and the site's jobs on it", ("shared", "reserved")),
    Boost("cpu-boost", "Off: slower on one core, and a lot cooler", ("on", "off")),
    DevCores("dev-cores", "The most `dev` may use of the 16 threads", ("10", "6", "3")),
    Service("torrents", "qBittorrent", "qbittorrent"),
    Service("jellyfin", "Jellyfin", "jellyfin"),
    Service("public-site", "The tunnel to peckhamr.com. Off: visitors get the last copy", "cloudflared-rig"),
]
BY_NAME = {s.name: s for s in SETTINGS_THERE_ARE}


def put(name: str, value: str) -> None:
    setting = BY_NAME.get(name)
    if not setting:
        raise SystemExit(f"rig-config: no setting {name!r}. There are: {', '.join(BY_NAME)}")
    # Any city Mullvad has is fine; the ones listed are what the bar shows.
    if value not in setting.values and name != "vpn-city":
        raise SystemExit(f"rig-config: {name} can be {', '.join(setting.values)}")
    STATE.mkdir(parents=True, exist_ok=True)
    setting.put(value)
    if setting.keep and not isinstance(setting, Service):
        part = SETTINGS.with_suffix(".part")
        part.write_text(json.dumps(read_json(SETTINGS) | {name: value}, indent=1))
        part.replace(SETTINGS)


def put_back() -> None:
    """At the start. One that fails doesn't keep the next from its turn."""
    wrong = []
    for name, value in read_json(SETTINGS).items():
        try:
            BY_NAME[name].put(value)
        except (KeyError, OSError, SystemExit) as e:
            wrong.append(f"{name}: {e}")
    if wrong:
        raise SystemExit("rig-config: " + "; ".join(wrong))


# ---- how it's doing ----


def cpu_temperature() -> int | None:
    for chip in Path("/sys/class/hwmon").glob("hwmon*"):
        if (chip / "name").read_text().strip() == "k10temp":
            return int((chip / "temp1_input").read_text()) // 1000
    return None


def health() -> dict:
    gpu = [number(x) for x in sh("nvidia-smi", "--query-gpu=temperature.gpu,power.draw,memory.used,memory.total", "--format=csv,noheader,nounits").split(",")]
    failed = [line.split()[0] for line in sh("systemctl", "list-units", "--state=failed", "--plain", "--no-legend").splitlines() if line.strip()]
    disks = []
    for name, at in (("system", "/"), ("hdd", "/srv/hdd"), ("games", "/mnt/games")):
        if at == "/" or os.path.ismount(at):
            total, used, _free = shutil.disk_usage(at)
            disks.append([name, round(100 * used / total)])
    return {
        "cpu_c": cpu_temperature(),
        "load": round(os.getloadavg()[0], 1),
        "gpu_c": gpu[0] if len(gpu) == 4 else None,
        "gpu_w": gpu[1] if len(gpu) == 4 else None,
        "vram": [gpu[2], gpu[3]] if len(gpu) == 4 else None,
        "up_s": int(float(Path("/proc/uptime").read_text().split()[0])),
        "failed": failed,
        "disks": disks,
    }


def do(what: str) -> None:
    if what == "windows":
        entry = re.search(r"^Boot([0-9A-F]{4})\*? Windows Boot Manager", sh("efibootmgr"), re.M)
        if not entry:
            raise SystemExit("rig-config: the firmware has no Windows entry (efibootmgr)")
        sh("efibootmgr", "--bootnext", entry[1], check=True)
    sh("systemctl", "reboot", check=True)


def main() -> None:
    p = argparse.ArgumentParser(prog="rig-config", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd")
    one = sub.add_parser("set")
    one.add_argument("name")
    one.add_argument("value")
    sub.add_parser("do").add_argument("what", choices=("reboot", "windows"))
    sub.add_parser("json")
    sub.add_parser("put-back")
    a = p.parse_args()
    if os.geteuid() and "RIG_CONFIG_STATE" not in os.environ:
        raise SystemExit("rig-config: as root (ssh root@rig rig-config)")
    if a.cmd == "set":
        put(a.name, a.value)
        print(f"{a.name}: {BY_NAME[a.name].get()}")
    elif a.cmd == "do":
        do(a.what)
    elif a.cmd == "put-back":
        put_back()
    elif a.cmd == "json":
        rows = {s.name: {"value": s.get(), "values": s.values, "about": s.about} for s in SETTINGS_THERE_ARE}
        print(json.dumps({"at": int(time.time()), "health": health(), "vpn": vpn(), "settings": rows}))
    else:
        for s in SETTINGS_THERE_ARE:
            now = s.get()
            print(f"{s.name:<14} {'  '.join(f'[{v}]' if v == now else v for v in dict.fromkeys([*s.values, now]) if v):<34} {s.about}")


if __name__ == "__main__":
    main()
