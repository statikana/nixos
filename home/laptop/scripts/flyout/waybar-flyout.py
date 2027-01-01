#!/usr/bin/env python3
"""
Monokai Pro Dark GTK4 Layer-Shell Flyout Center for Waybar.
Its sharp-cornered tabs:
  - hwmon : Live CPU, RAM/Swap, Package/NVMe/dGPU thermals, ThinkFan mode switch, Top Procs
  - quick : Wi-Fi, Bluetooth, Mic & Night Light tiles, Volume/Mic/Brightness sliders + Sink/Source switch, Screen Cast, Media
  - privacy : Who knows what about this laptop's traffic (scripts/privacy/who_knows.py), the way out (rig, WARP), Tor on top of it, DNS, the locks, and the rig's own traffic
  - rig : The rig's health and settings (scripts/rig/rig.py), its VPN, services and restart
  - screen : Whether the screen locks when idle, and whether closing the lid suspends
  - power : Battery hero + 85%/100% Charge Cap, Power Profile, Optimizations grid, Power Actions (Lock/Suspend/Reboot/Power Off)

Runs as a lightweight warm daemon (0% CPU when hidden, <5ms popup on click)
controlled via $XDG_RUNTIME_DIR/waybar-flyout.sock.
"""

import glob
import json
import os
import re
import socket
import subprocess
import sys
import threading
import time

# Build a clean environment for child processes BEFORE GTK4 preload vars matter
CLEAN_ENV = os.environ.copy()
for _k in ("LD_PRELOAD", "LD_LIBRARY_PATH", "PYTHONPATH", "GI_TYPELIB_PATH"):
    CLEAN_ENV.pop(_k, None)
_std_bins = "/run/wrappers/bin:/home/ryan/.nix-profile/bin:/etc/profiles/per-user/ryan/bin:/run/current-system/sw/bin"
CLEAN_ENV["PATH"] = f"{_std_bins}:{CLEAN_ENV.get('PATH', '')}"

import gi  # noqa: E402

gi.require_version("Gdk", "4.0")
gi.require_version("Gtk", "4.0")
gi.require_version("Gtk4LayerShell", "1.0")
from gi.repository import Gdk, GLib, Gtk, Gtk4LayerShell, Pango  # noqa: E402

RUNTIME_DIR = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
SOCK_PATH = os.path.join(RUNTIME_DIR, "waybar-flyout.sock")
SCRIPTS_DIR = "/home/ryan/nixos/home/laptop/scripts"

# In the order of what opens them in the bar (test_order.py)
TABS = [
    ("privacy", "󰈈", "Privacy"),
    ("rig", "󰒋", "Rig"),
    ("hwmon", "󰘚", "Hardware"),
    ("quick", "󰒓", "Controls"),
    ("screen", "󰌢", "Screen"),
    ("power", "󰁹", "Power"),
]

sys.path[:0] = [f"{SCRIPTS_DIR}/privacy", f"{SCRIPTS_DIR}/rig"]
import rig as the_rig  # noqa: E402
import who_knows  # noqa: E402

CSS = """
window.flyout-backdrop {
    background-color: transparent;
}

.flyout-card {
    background-color: #221f22;
    border: 1px solid #3a373b;
    border-radius: 6px;
    padding: 15px;
    box-shadow: 0 12px 32px rgba(0, 0, 0, 0.72);
    color: #fcfcfa;
    font-family: "JetBrainsMono Nerd Font", "JetBrains Mono", sans-serif;
    font-size: 13.5px;
}

.tab-bar {
    background-color: #19181a;
    border: 1px solid #353236;
    border-radius: 4px;
    padding: 3px;
    margin-bottom: 6px;
}

button.tab-btn {
    background: transparent;
    border: 1px solid transparent;
    border-radius: 3px;
    padding: 8px 4px;
    color: #939293;
    font-weight: 600;
    font-size: 12.5px;
    box-shadow: none;
}

.tab-icon { font-size: 16px; }
.tab-label { font-size: 11.5px; }

button.tab-btn:hover {
    color: #fcfcfa;
    background-color: rgba(252, 252, 250, 0.06);
}

button.tab-btn.active {
    background-color: rgba(255, 216, 102, 0.14);
    border: 1px solid rgba(255, 216, 102, 0.55);
    color: #ffd866;
}

.section-box {
    background-color: #19181a;
    border: 1px solid #353236;
    border-radius: 4px;
    padding: 12px 14px;
}

.section-title {
    color: #fcfcfa;
    font-weight: 600;
    font-size: 13.5px;
}

.section-value {
    color: #e2e1de;
    font-weight: 600;
    font-size: 13px;
}

.dim-label {
    color: #727072;
    font-size: 12px;
}

.sub-label {
    color: #939293;
    font-size: 12.5px;
}

.stat-cell {
    background-color: #221f22;
    border: 1px solid #353236;
    border-radius: 4px;
    padding: 8px 10px;
}

.stat-key {
    color: #727072;
    font-size: 11.5px;
}

.stat-val {
    color: #fcfcfa;
    font-weight: 600;
    font-size: 13px;
}

.stat-val.warn {
    color: #fc9867;
}

.stat-val.crit {
    color: #ff6188;
}

.stat-val.good {
    color: #a9dc76;
}

progressbar trough {
    min-height: 8px;
    border-radius: 3px;
    background-color: #2d2a2e;
}

progressbar progress {
    min-height: 8px;
    border-radius: 3px;
    background-color: #ffd866;
}

progressbar.warn progress {
    background-color: #fc9867;
}

progressbar.crit progress {
    background-color: #ff6188;
}

progressbar.good progress {
    background-color: #a9dc76;
}

.seg-bar {
    background-color: #221f22;
    border: 1px solid #3a373b;
    border-radius: 4px;
    padding: 3px;
}

button.seg-btn {
    background: transparent;
    border: 1px solid transparent;
    border-radius: 3px;
    padding: 7px 10px;
    color: #939293;
    font-size: 13px;
    font-weight: 500;
    box-shadow: none;
}

button.seg-btn:hover {
    color: #fcfcfa;
    background-color: rgba(252, 252, 250, 0.06);
}

button.seg-btn:disabled {
    color: #524e53;
}

button.seg-btn.active {
    background-color: rgba(255, 216, 102, 0.15);
    border: 1px solid #ffd866;
    color: #ffd866;
    font-weight: 600;
}

.tile-wrap {
    background-color: #19181a;
    border: 1px solid #353236;
    border-radius: 4px;
}

.tile-wrap.active {
    background-color: rgba(255, 216, 102, 0.13);
    border: 1px solid rgba(255, 216, 102, 0.55);
}

button.tile-main {
    background: transparent;
    border: none;
    border-radius: 3px;
    padding: 10px 12px;
    color: #fcfcfa;
    box-shadow: none;
}

button.tile-main:hover {
    background-color: rgba(252, 252, 250, 0.05);
}

.tile-wrap.active button.tile-main {
    color: #ffd866;
}

button.tile-more {
    background: transparent;
    border: none;
    border-left: 1px solid rgba(252, 252, 250, 0.09);
    border-radius: 0 3px 3px 0;
    padding: 0 11px;
    font-size: 15px;
    color: #939293;
    box-shadow: none;
}

button.tile-more:hover {
    color: #ffd866;
    background-color: rgba(255, 216, 102, 0.08);
}

.tile-title {
    font-weight: 600;
    font-size: 13px;
}

.tile-sub {
    color: #939293;
    font-size: 11.5px;
}

.tile-wrap.active .tile-sub {
    color: #e2e1de;
}

button.icon-btn {
    background-color: #221f22;
    border: 1px solid #3a373b;
    border-radius: 4px;
    padding: 6px 11px;
    font-size: 16px;
    color: #fcfcfa;
    box-shadow: none;
}

button.icon-btn:hover {
    border: 1px solid #ffd866;
    color: #ffd866;
}

button.icon-btn.muted {
    color: #727072;
}

button.mini-icon-btn {
    background-color: #221f22;
    border: 1px solid #3a373b;
    border-radius: 4px;
    padding: 2px 8px;
    font-size: 13px;
    color: #939293;
    box-shadow: none;
}

button.mini-icon-btn:hover {
    border: 1px solid #ffd866;
    color: #ffd866;
}

button.dev-chip {
    background-color: #221f22;
    border: 1px solid #3a373b;
    border-radius: 4px;
    padding: 5px 9px;
    font-size: 11.5px;
    color: #939293;
    box-shadow: none;
}

button.dev-chip:hover {
    border: 1px solid rgba(255, 216, 102, 0.65);
    color: #ffd866;
    background-color: rgba(255, 216, 102, 0.08);
}

button.action-btn {
    background-color: #19181a;
    border: 1px solid #3a373b;
    border-radius: 4px;
    padding: 9px 14px;
    color: #e2e1de;
    font-size: 13px;
    font-weight: 500;
    box-shadow: none;
}

button.action-btn:hover {
    background-color: rgba(255, 216, 102, 0.14);
    border: 1px solid #ffd866;
    color: #ffd866;
}

button.power-act-btn {
    background-color: #19181a;
    border: 1px solid #353236;
    border-radius: 4px;
    padding: 7px 6px;
    color: #e2e1de;
    font-size: 12px;
    font-weight: 600;
    box-shadow: none;
}

button.power-act-btn:hover {
    background-color: rgba(255, 216, 102, 0.14);
    border: 1px solid #ffd866;
    color: #ffd866;
}

button.power-act-btn.danger:hover {
    background-color: rgba(255, 97, 136, 0.14);
    border: 1px solid rgba(255, 97, 136, 0.65);
    color: #ff6188;
}

button.power-act-btn.armed {
    background-color: rgba(255, 97, 136, 0.22);
    border: 1px solid #ff6188;
    color: #ff6188;
}

scale trough {
    min-height: 8px;
    border-radius: 3px;
    background-color: #2d2a2e;
}

scale highlight {
    min-height: 8px;
    border-radius: 3px;
    background-color: #ffd866;
}

scale slider {
    min-width: 16px;
    min-height: 16px;
    margin: -5px 0;
    border-radius: 4px;
    background-color: #fcfcfa;
    border: 1px solid #ffd866;
    box-shadow: none;
}

.proc-row {
    font-size: 12px;
    color: #e2e1de;
}

/* Not .dim-label: GTK fades that one further, too far for something to read */
.note {
    color: #a9a7a9;
    font-size: 12px;
}

.seg-bar.tight { padding: 2px; }
.seg-bar.tight button.seg-btn { padding: 4px 6px; font-size: 12px; }

.verdict {
    font-weight: 600;
    font-size: 14.5px;
    color: #fcfcfa;
}

.verdict.hidden, .rig-line.hidden { color: #a9dc76; }
.verdict.alarm, .rig-line.alarm { color: #ff6188; }

.rig-line {
    color: #e2e1de;
    font-size: 12.5px;
}

.party {
    color: #e2e1de;
    font-weight: 600;
    font-size: 13px;
}

.dot {
    font-size: 15px;
    color: #524e53;
}

.dot.part { color: #939293; }
.dot.all { color: #ffd866; }
.watches .party, .watches .dot.all { color: #ff6188; }

.behavior-label {
    color: #939293;
    font-size: 12px;
    font-weight: 600;
}
"""


def _ensure_hypr_env(env):
    if "HYPRLAND_INSTANCE_SIGNATURE" not in env:
        hypr_dir = os.path.join(RUNTIME_DIR, "hypr")
        if os.path.isdir(hypr_dir):
            entries = sorted(os.listdir(hypr_dir))
            if entries:
                env["HYPRLAND_INSTANCE_SIGNATURE"] = entries[0]
    return env


def read_file(path, default=""):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read().strip()
    except OSError:
        return default


def read_int(path, default=0):
    val = read_file(path, "")
    try:
        return int(val)
    except ValueError:
        return default


def run_out(cmd, timeout=1.5):
    try:
        res = subprocess.run(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=timeout,
            env=_ensure_hypr_env(CLEAN_ENV.copy()),
        )
        return res.stdout.strip(), res.returncode
    except Exception:
        return "", 1


def spawn_detached(cmd):
    subprocess.Popen(
        cmd,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
        env=_ensure_hypr_env(CLEAN_ENV.copy()),
    )


def _shorten_audio_name(name: str) -> str:
    s = name.strip()
    for prefix in (
        "Alder Lake PCH-P High Definition Audio Controller ",
        "Raptor Lake High Definition Audio Controller ",
        "Built-in Audio ",
        "Family 17h/19h HD Audio Controller ",
    ):
        if s.startswith(prefix):
            s = s[len(prefix) :]
    s = re.sub(r"\s*\[vol:[^\]]*\]\s*$", "", s)
    s = s.replace(" Output (Stereo)", "").replace(" (Stereo)", "")
    s = s.replace("HDMI / DisplayPort ", "HDMI/DP ")
    s = s.replace("Digital Microphone", "Digital Mic")
    s = s.replace("Stereo Microphone", "Stereo Mic")
    s = s.replace("Analog Stereo", "Analog")
    s = s.strip()
    return s[:22] if len(s) > 22 else (s or "Audio")


def _signal_waybar_inhibit():
    run_out(["pkill", "-x", "-RTMIN+12", r"(\.waybar-wrapped|waybar)"], timeout=0.4)


class TelemetryReader:
    """Fast sysfs / procfs state reader reusing the logic from scripts/stats & scripts/power."""

    def __init__(self):
        self.prev_cpu = None
        self.last_cpu_pct = 0

    def sample_cpu_pct(self):
        line = read_file("/proc/stat").splitlines()
        if not line:
            return self.last_cpu_pct
        parts = line[0].split()
        nums = [int(x) for x in parts[1:9]]
        idle = nums[3] + nums[4]
        total = sum(nums)
        if self.prev_cpu is not None:
            dt = total - self.prev_cpu[0]
            di = idle - self.prev_cpu[1]
            if dt > 0:
                self.last_cpu_pct = max(0, min(100, int(100 * (dt - di) / dt)))
        self.prev_cpu = (total, idle)
        return self.last_cpu_pct

    def read_hwmon_fast(self):
        cpu_pct = self.sample_cpu_pct()
        load_parts = read_file("/proc/loadavg", "0.00 0.00 0.00").split()
        load_str = " · ".join(load_parts[:3])

        freqs = []
        for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq"):
            v = read_int(p, 0)
            if v > 0:
                freqs.append(v / 1_000_000.0)
        avg_ghz = sum(freqs) / len(freqs) if freqs else 0.0
        max_ghz = max(freqs) if freqs else 0.0

        pl1 = read_int("/sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw", 0) // 1_000_000
        pl2 = read_int("/sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw", 0) // 1_000_000

        # Memory & Swap (/proc/meminfo)
        mem = {}
        for ln in read_file("/proc/meminfo").splitlines():
            if ":" in ln:
                k, rest = ln.split(":", 1)
                toks = rest.strip().split()
                if toks and toks[0].isdigit():
                    mem[k] = int(toks[0])
        mt = mem.get("MemTotal", 1)
        ma = mem.get("MemAvailable", mt)
        mu = max(0, mt - ma)
        ram_pct = int(100 * mu / max(1, mt))
        st = mem.get("SwapTotal", 0)
        sf = mem.get("SwapFree", 0)
        su = max(0, st - sf)

        # ThinkPad thermal + coretemp + nvme + fan + dGPU
        tp_raw = read_file("/proc/acpi/ibm/thermal", "")
        tp_temps = [
            int(x)
            for x in tp_raw.replace("temperatures:", "").split()
            if x.lstrip("-").isdigit() and int(x) > 0
        ]
        pkg_temp = max(tp_temps) if tp_temps else 40

        nvme_temp = "?"
        core_min, core_max = 999, 0
        for h in glob.glob("/sys/class/hwmon/hwmon*"):
            hname = read_file(os.path.join(h, "name"))
            if hname == "nvme":
                t = read_int(os.path.join(h, "temp1_input"), 0)
                if t > 0:
                    nvme_temp = f"{t // 1000}°C"
            elif hname == "coretemp":
                for ti in glob.glob(os.path.join(h, "temp*_input")):
                    lbl = read_file(ti.replace("_input", "_label"))
                    if lbl.startswith("Core"):
                        ct = read_int(ti, 0) // 1000
                        core_min = min(core_min, ct)
                        core_max = max(core_max, ct)

        fan_txt = read_file("/proc/acpi/ibm/fan", "")
        m_rpm = re.search(r"speed:\s*(\d+)", fan_txt)
        fan_rpm = int(m_rpm.group(1)) if m_rpm else 0
        m_lvl = re.search(r"level:\s*(\S+)", fan_txt)
        fan_lvl = m_lvl.group(1) if m_lvl else "?"
        fan_mode = read_file("/run/fan-mode", "") or read_file(os.path.join(RUNTIME_DIR, "fan-mode"), "auto") or "auto"

        dgpu = read_file("/sys/bus/pci/devices/0000:01:00.0/power_state", "?")

        return {
            "cpu_pct": cpu_pct,
            "avg_ghz": avg_ghz,
            "max_ghz": max_ghz,
            "load_str": load_str,
            "pl1": pl1,
            "pl2": pl2,
            "ram_pct": ram_pct,
            "used_gib": mu / 1048576.0,
            "total_gib": mt / 1048576.0,
            "avail_gib": ma / 1048576.0,
            "swap_used_gib": su / 1048576.0,
            "swap_total_gib": st / 1048576.0,
            "pkg_temp": pkg_temp,
            "core_spread": f"{core_min}–{core_max}°C" if core_max > 0 else f"{pkg_temp}°C",
            "nvme_temp": nvme_temp,
            "dgpu": dgpu,
            "fan_rpm": fan_rpm,
            "fan_lvl": fan_lvl,
            "fan_mode": fan_mode,
        }

    def read_top_procs(self):
        out, _ = run_out(["ps", "-eo", "pcpu=,rss=,comm=", "--sort=-pcpu"], timeout=0.6)
        rows = []
        for ln in out.splitlines()[:4]:
            parts = ln.strip().split(None, 2)
            if len(parts) == 3:
                pcpu, rss_s, comm = parts
                try:
                    gib = int(rss_s) / 1048576.0
                    mem_s = f"{gib:.1f}G" if gib >= 1.0 else f"{int(rss_s) // 1024}M"
                except ValueError:
                    mem_s = "?"
                rows.append((comm[:20], f"{float(pcpu):4.1f}%", mem_s))
        return rows

    def read_lid_screen_state(self):
        out, _ = run_out(
            ["systemctl", "--user", "is-active", "waybar-lid-inhibit.service", "waybar-screen-awake.service"],
            timeout=0.5,
        )
        lines = out.splitlines()
        lid_active = len(lines) >= 1 and lines[0].strip() == "active"
        awake_active = len(lines) >= 2 and lines[1].strip() == "active"
        return {
            "lid_mode": "keep" if lid_active else "suspend",
            "screen_mode": "awake" if awake_active else "auto",
        }

    def read_power_fast(self):
        ac = read_int("/sys/class/power_supply/AC/online", 1)
        cap = read_int("/sys/class/power_supply/BAT0/capacity", 0)
        status = read_file("/sys/class/power_supply/BAT0/status", "Unknown")
        power_uw = read_int("/sys/class/power_supply/BAT0/power_now", 0)
        power_w = power_uw / 1_000_000.0
        en_now = read_int("/sys/class/power_supply/BAT0/energy_now", 0)
        en_full = read_int("/sys/class/power_supply/BAT0/energy_full", 1)
        en_des = read_int("/sys/class/power_supply/BAT0/energy_full_design", 1)
        cycles = read_int("/sys/class/power_supply/BAT0/cycle_count", 0)
        stop_thr = read_int("/sys/class/power_supply/BAT0/charge_control_end_threshold", 100)

        health = int(round(100.0 * en_full / max(1, en_des)))
        eta_str = ""
        if power_uw > 500_000:
            if status == "Discharging":
                hrs = en_now / power_uw
                eta_str = f"{int(hrs)}h {int((hrs % 1) * 60):02d}m left"
            elif status == "Charging" and en_full > en_now:
                hrs = (en_full - en_now) / power_uw
                eta_str = f"{int(hrs)}h {int((hrs % 1) * 60):02d}m to full"

        mode = read_file("/run/power-mode", "") or read_file(os.path.join(RUNTIME_DIR, "power-mode"), "balanced") or "balanced"
        acpi_prof = read_file("/sys/firmware/acpi/platform_profile", "unknown")
        no_turbo = read_int("/sys/devices/system/cpu/intel_pstate/no_turbo", 0)
        epp = read_file("/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference", "?")
        pl1 = read_int("/sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw", 0) // 1_000_000
        pl2 = read_int("/sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw", 0) // 1_000_000
        aspm_raw = read_file("/sys/module/pcie_aspm/parameters/policy", "")
        m_aspm = re.search(r"\[([^\]]+)\]", aspm_raw)
        aspm = m_aspm.group(1) if m_aspm else (aspm_raw or "?")
        dgpu = read_file("/sys/bus/pci/devices/0000:01:00.0/power_state", "?")

        return {
            "ac": ac,
            "cap": cap,
            "status": status,
            "power_w": power_w,
            "health": health,
            "cycles": cycles,
            "stop_thr": stop_thr,
            "eta_str": eta_str,
            "mode": mode,
            "acpi_prof": acpi_prof,
            "turbo": "Off" if no_turbo == 1 else "On",
            "epp": epp,
            "rapl": f"{pl1}W / {pl2}W",
            "aspm": aspm,
            "dgpu": "D3cold Off" if dgpu == "D3cold" else dgpu,
            "hz": "60 Hz (BAT)" if ac == 0 else "165 Hz (AC)",
        }

    def _parse_wpctl_audio(self):
        out, rc = run_out(["wpctl", "status"], timeout=0.6)
        sinks = []
        sources = []
        if rc != 0 or not out:
            return sinks, sources

        in_audio = False
        section = None
        for raw in out.splitlines():
            stripped = raw.strip()
            if stripped == "Audio":
                in_audio = True
                section = None
                continue
            if stripped in ("Video", "Settings"):
                in_audio = False
                section = None
                continue
            if not in_audio:
                continue
            if "Sinks:" in raw:
                section = "sinks"
                continue
            if "Sources:" in raw:
                section = "sources"
                continue
            if "Devices:" in raw or "Filters:" in raw or "Streams:" in raw:
                section = None
                continue
            if section in ("sinks", "sources"):
                m = re.match(r"^[\s│├└─]*(\*)?\s*(\d+)\.\s+(.+)$", raw)
                if m:
                    is_def = m.group(1) == "*"
                    dev_id = m.group(2)
                    full_name = re.sub(r"\s*\[vol:[^\]]*\]\s*$", "", m.group(3)).strip()
                    short_name = _shorten_audio_name(full_name)
                    item = (dev_id, full_name, short_name, is_def)
                    if section == "sinks":
                        sinks.append(item)
                    else:
                        sources.append(item)
        return sinks, sources

    def read_quick_state(self):
        bri_cur = read_int("/sys/class/backlight/intel_backlight/brightness", 100)
        bri_max = max(1, read_int("/sys/class/backlight/intel_backlight/max_brightness", 100))
        bri_pct = int(round(100.0 * bri_cur / bri_max))

        wifi_blocked = False
        bt_blocked = False
        for rfk in glob.glob("/sys/class/rfkill/rfkill*"):
            rtype = read_file(os.path.join(rfk, "type"))
            soft = read_int(os.path.join(rfk, "soft"), 0)
            if rtype == "wlan" and soft == 1:
                wifi_blocked = True
            elif rtype == "bluetooth" and soft == 1:
                bt_blocked = True

        vol_out, _ = run_out(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"], timeout=0.6)
        vol_pct = 50
        vol_muted = "[MUTED]" in vol_out
        m_v = re.search(r"Volume:\s*([0-9.]+)", vol_out)
        if m_v:
            vol_pct = int(round(float(m_v.group(1)) * 100))

        mic_out, _ = run_out(["wpctl", "get-volume", "@DEFAULT_AUDIO_SOURCE@"], timeout=0.6)
        mic_muted = "[MUTED]" in mic_out
        mic_pct = 100
        m_m = re.search(r"Volume:\s*([0-9.]+)", mic_out)
        if m_m:
            mic_pct = int(round(float(m_m.group(1)) * 100))

        wifi_ssid = "Disconnected"
        wifi_connected = False
        if not wifi_blocked:
            nm_out, _ = run_out(["nmcli", "-t", "-f", "TYPE,STATE,CONNECTION", "dev"], timeout=0.8)
            for ln in nm_out.splitlines():
                parts = ln.split(":", 2)
                if len(parts) >= 3 and parts[0] in ("wifi", "ethernet") and parts[1] == "connected":
                    wifi_connected = True
                    wifi_ssid = parts[2] if parts[0] == "wifi" else f"Wired ({parts[2]})"
                    break
            if not wifi_connected:
                wifi_ssid = "Enabled"
        else:
            wifi_ssid = "Off"

        bt_on = False
        bt_sub = "Off"
        if not bt_blocked:
            bt_show, _ = run_out(["bluetoothctl", "show"], timeout=0.7)
            if "Powered: yes" in bt_show:
                bt_on = True
                bt_devs, _ = run_out(["bluetoothctl", "devices", "Connected"], timeout=0.7)
                dev_lines = [d for d in bt_devs.splitlines() if d.startswith("Device ")]
                if len(dev_lines) == 1:
                    bt_sub = dev_lines[0].split(" ", 2)[2][:18]
                elif len(dev_lines) > 1:
                    bt_sub = f"{len(dev_lines)} connected"
                else:
                    bt_sub = "On"

        p_stat, rc_p = run_out(["playerctl", "status"], timeout=0.5)
        media_active = rc_p == 0 and p_stat in ("Playing", "Paused")
        media_title = ""
        if media_active:
            meta, _ = run_out(
                ["playerctl", "metadata", "--format", "{{title}} — {{artist}}"],
                timeout=0.5,
            )
            media_title = meta.strip(" —")[:42] or "Media Active"

        dgpu = read_file("/sys/bus/pci/devices/0000:01:00.0/power_state", "?")
        mon_out, rc_m = run_out(["hyprctl", "monitors", "all", "-j"], timeout=0.6)
        mons = []
        if rc_m == 0 and mon_out:
            try:
                mons = json.loads(mon_out)
            except Exception:
                mons = []

        internal_mon = next((m for m in mons if str(m.get("name", "")).startswith("eDP")), None)
        ext_mons = [m for m in mons if not str(m.get("name", "")).startswith("eDP")]
        active_ext = [m for m in ext_mons if not m.get("disabled", False)]
        int_enabled = True if internal_mon is None else not internal_mon.get("disabled", False)

        if not ext_mons:
            cast_mode = "laptop"
            cast_detail = "No display · dGPU asleep" if dgpu == "D3cold" else f"No display · dGPU {dgpu}"
        elif not active_ext:
            cast_mode = "laptop"
            cast_detail = f"{ext_mons[0].get('name', 'Ext')} standby"
        else:
            ext0 = active_ext[0]
            ext_name = ext0.get("name", "Ext")
            ext_res = f"{ext0.get('width', 0)}x{ext0.get('height', 0)}"
            target_lbl = f"{ext_name} ({ext_res})" if len(active_ext) == 1 else f"{len(active_ext)} displays"
            if not int_enabled:
                cast_mode = "external"
                cast_detail = f"Docked → {target_lbl}"
            elif any(m.get("mirrorOf") not in (None, "", "none") for m in active_ext):
                cast_mode = "mirror"
                cast_detail = f"Mirroring → {target_lbl}"
            else:
                cast_mode = "extend"
                cast_detail = f"Extended → {target_lbl}"

        night_out, _ = run_out(["bash", f"{SCRIPTS_DIR}/display/nightlight.sh", "status"], timeout=0.5)
        night_parts = night_out.split()
        night_on = len(night_parts) >= 1 and night_parts[0] == "on"
        night_temp = night_parts[1] if len(night_parts) >= 2 else "4000"

        sinks, sources = self._parse_wpctl_audio()
        active_sink = next((x[2] for x in sinks if x[3]), sinks[0][2] if sinks else "Speaker")
        active_source = next((x[2] for x in sources if x[3]), sources[0][2] if sources else "Mic")

        return {
            "vol_pct": max(0, min(100, vol_pct)),
            "vol_muted": vol_muted,
            "mic_pct": max(0, min(100, mic_pct)),
            "mic_muted": mic_muted,
            "bri_pct": max(5, min(100, bri_pct)),
            "wifi_on": not wifi_blocked,
            "wifi_ssid": wifi_ssid,
            "bt_on": bt_on,
            "bt_sub": bt_sub,
            "night_on": night_on,
            "night_temp": night_temp,
            "sinks": sinks,
            "sources": sources,
            "active_sink": active_sink,
            "active_source": active_source,
            "cast_mode": cast_mode,
            "cast_detail": cast_detail,
            "media_active": media_active,
            "media_playing": p_stat == "Playing",
            "media_title": media_title,
        }


class FlyoutWindow(Gtk.Window):
    def __init__(self, app: "FlyoutApp", initial_tab: str):
        super().__init__(application=app)
        self.app_ref = app
        self.telemetry = app.telemetry
        self.active_tab = initial_tab if initial_tab in [t[0] for t in TABS] else "quick"
        self.alive = True
        self.last_vol_drag = 0.0
        self.last_mic_drag = 0.0
        self.last_bri_drag = 0.0
        self._vol_timer = None
        self._mic_timer = None
        self._bri_timer = None
        self._pending_vol = None
        self._pending_mic = None
        self._pending_bri = None
        self._updating_sliders = False
        self._cast_busy = False
        self._privacy_busy = False
        self._privacy_shown = None
        self._switching = False
        self._rig_asked = 0.0
        self._rig_busy = False
        self._rig_changing = False
        self._audio_sinks = []
        self._audio_sources = []
        self._armed_power_action = None
        self._arm_timer_id = None

        self.add_css_class("flyout-backdrop")
        Gtk4LayerShell.init_for_window(self)
        Gtk4LayerShell.set_namespace(self, "waybar-flyout")
        Gtk4LayerShell.set_layer(self, Gtk4LayerShell.Layer.TOP)
        Gtk4LayerShell.set_exclusive_zone(self, 0)
        Gtk4LayerShell.set_anchor(self, Gtk4LayerShell.Edge.TOP, True)
        Gtk4LayerShell.set_anchor(self, Gtk4LayerShell.Edge.BOTTOM, True)
        Gtk4LayerShell.set_anchor(self, Gtk4LayerShell.Edge.LEFT, True)
        Gtk4LayerShell.set_anchor(self, Gtk4LayerShell.Edge.RIGHT, True)
        Gtk4LayerShell.set_keyboard_mode(self, Gtk4LayerShell.KeyboardMode.ON_DEMAND)

        key_ctrl = Gtk.EventControllerKey()
        key_ctrl.connect("key-pressed", self._on_key_pressed)
        self.add_controller(key_ctrl)

        overlay = Gtk.Overlay()
        self.set_child(overlay)

        # Transparent click-outside backdrop (only receives clicks outside `card`)
        backdrop = Gtk.Box()
        backdrop.set_hexpand(True)
        backdrop.set_vexpand(True)
        bg_click = Gtk.GestureClick()
        bg_click.connect("released", lambda *_: self.close_flyout())
        backdrop.add_controller(bg_click)
        overlay.set_child(backdrop)

        # Top-right Flyout Card (NO gesture controller attached so child buttons/sliders receive all clicks!)
        card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        card.add_css_class("flyout-card")
        card.set_can_target(True)
        card.set_halign(Gtk.Align.END)
        card.set_valign(Gtk.Align.START)
        card.set_margin_top(8)
        card.set_margin_end(10)
        card.set_size_request(500, -1)
        overlay.add_overlay(card)

        # Top Tab Switcher
        tab_bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=3)
        tab_bar.add_css_class("tab-bar")
        tab_bar.set_homogeneous(True)
        self.tab_btns = {}
        for tid, icon, label in TABS:
            words = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
            for css, text in (("tab-icon", icon), ("tab-label", label)):
                line = Gtk.Label(label=text)
                line.add_css_class(css)
                words.append(line)
            b = Gtk.Button()
            b.set_child(words)
            b.add_css_class("tab-btn")
            b.connect("clicked", lambda _, t=tid: self.switch_tab(t))
            tab_bar.append(b)
            self.tab_btns[tid] = b
        card.append(tab_bar)

        self.stack = Gtk.Stack()
        self.stack.set_transition_type(Gtk.StackTransitionType.CROSSFADE)
        self.stack.set_transition_duration(110)
        self.stack.set_vhomogeneous(False)  # each tab as tall as it needs
        card.append(self.stack)

        self._build_hwmon_tab()
        self._build_quick_tab()
        self._build_privacy_tab()
        self._build_rig_tab()
        self._build_screen_tab()
        self._build_power_tab()

        self.switch_tab(self.active_tab)
        self._timer_id = GLib.timeout_add(2000, self._periodic_refresh)
        self.connect("close-request", self._on_close_req)

    def _on_key_pressed(self, _ctrl, keyval, _keycode, _state):
        if keyval == Gdk.KEY_Escape:
            self.close_flyout()
            return True
        return False

    def _on_close_req(self, *_):
        self.alive = False
        if self._timer_id:
            GLib.source_remove(self._timer_id)
            self._timer_id = None
        if self._arm_timer_id:
            GLib.source_remove(self._arm_timer_id)
            self._arm_timer_id = None
        if self.app_ref.win is self:
            self.app_ref.win = None
        return False

    def close_flyout(self):
        if self.alive:
            self.close()

    def switch_tab(self, tab_id: str):
        if tab_id not in self.tab_btns:
            return
        self.active_tab = tab_id
        for tid, btn in self.tab_btns.items():
            if tid == tab_id:
                btn.add_css_class("active")
            else:
                btn.remove_css_class("active")
        self.stack.set_visible_child_name(tab_id)
        self.refresh_active_tab()

    def _periodic_refresh(self):
        if not self.alive:
            return False
        self.refresh_active_tab()
        return True

    def refresh_active_tab(self):
        if not self.alive:
            return
        if self.active_tab == "hwmon":
            self._update_hwmon_ui(self.telemetry.read_hwmon_fast())
            threading.Thread(target=self._bg_procs, daemon=True).start()
        elif self.active_tab == "power":
            self._update_power_ui(self.telemetry.read_power_fast())
        elif self.active_tab == "quick":
            threading.Thread(target=self._bg_quick, daemon=True).start()
        elif self.active_tab == "privacy":
            self._refresh_privacy()
        elif self.active_tab == "rig":
            self._refresh_rig()
        elif self.active_tab == "screen":
            state = self.telemetry.read_lid_screen_state()
            self._apply_lid_screen_labels(state["screen_mode"], state["lid_mode"])

    # ===================== TAB 1: HARDWARE MONITOR =====================
    def _build_hwmon_tab(self):
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)

        # CPU Box
        cpu_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=7)
        cpu_box.add_css_class("section-box")
        r1 = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        t_cpu = Gtk.Label(label="󰘚  Processor", xalign=0)
        t_cpu.add_css_class("section-title")
        t_cpu.set_hexpand(True)
        self.lbl_cpu_val = Gtk.Label(label="0% · 0.00 GHz", xalign=1)
        self.lbl_cpu_val.add_css_class("section-value")
        r1.append(t_cpu)
        r1.append(self.lbl_cpu_val)
        self.bar_cpu = Gtk.ProgressBar()
        self.lbl_cpu_sub = Gtk.Label(label="Load 0.00   ·   RAPL 0W / 0W", xalign=0)
        self.lbl_cpu_sub.add_css_class("dim-label")
        cpu_box.append(r1)
        cpu_box.append(self.bar_cpu)
        cpu_box.append(self.lbl_cpu_sub)
        root.append(cpu_box)

        # Memory Box
        mem_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=7)
        mem_box.add_css_class("section-box")
        r2 = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        t_mem = Gtk.Label(label="󰍛  Memory", xalign=0)
        t_mem.add_css_class("section-title")
        t_mem.set_hexpand(True)
        self.lbl_mem_val = Gtk.Label(label="0.0 / 0.0 GiB", xalign=1)
        self.lbl_mem_val.add_css_class("section-value")
        r2.append(t_mem)
        r2.append(self.lbl_mem_val)
        self.bar_mem = Gtk.ProgressBar()
        self.lbl_mem_sub = Gtk.Label(label="Available 0.0 GiB   ·   Swap 0.0 GiB", xalign=0)
        self.lbl_mem_sub.add_css_class("dim-label")
        mem_box.append(r2)
        mem_box.append(self.bar_mem)
        mem_box.append(self.lbl_mem_sub)
        root.append(mem_box)

        # Sensors 3-column row
        sens_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        sens_row.set_homogeneous(True)
        self.lbl_pkg_temp = self._make_stat_cell(sens_row, "Package Temp", "40°C")
        self.lbl_nvme_temp = self._make_stat_cell(sens_row, "NVMe SSD", "--")
        self.lbl_dgpu_state = self._make_stat_cell(sens_row, "RTX A2000", "--")
        root.append(sens_row)

        # Fan Control Segmented Box
        fan_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        fan_box.add_css_class("section-box")
        rf = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        tf = Gtk.Label(label="󰈐  ThinkFan Cooling", xalign=0)
        tf.add_css_class("section-title")
        tf.set_hexpand(True)
        self.lbl_fan_rpm = Gtk.Label(label="0 RPM", xalign=1)
        self.lbl_fan_rpm.add_css_class("dim-label")
        rf.append(tf)
        rf.append(self.lbl_fan_rpm)
        fan_box.append(rf)

        seg_fan = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=3)
        seg_fan.add_css_class("seg-bar")
        seg_fan.set_homogeneous(True)
        self.fan_btns = {}
        for mode, label in [("quiet", "󰠝  Quiet"), ("auto", "󰈐  Auto"), ("max", "󰈐  Max")]:
            b = Gtk.Button(label=label)
            b.add_css_class("seg-btn")
            b.connect("clicked", lambda _, m=mode: self._set_fan_mode(m))
            seg_fan.append(b)
            self.fan_btns[mode] = b
        fan_box.append(seg_fan)
        root.append(fan_box)

        # Top Processes Box
        proc_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=5)
        proc_box.add_css_class("section-box")
        tp = Gtk.Label(label="Top Active Processes", xalign=0)
        tp.add_css_class("dim-label")
        proc_box.append(tp)
        self.proc_labels = []
        for _ in range(4):
            lbl = Gtk.Label(label="", xalign=0)
            lbl.add_css_class("proc-row")
            proc_box.append(lbl)
            self.proc_labels.append(lbl)
        root.append(proc_box)

        # Footer Launchers
        foot = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        foot.set_homogeneous(True)
        btn_tui = Gtk.Button(label="󰘚  Per-Core TUI")
        btn_tui.add_css_class("action-btn")
        btn_tui.connect(
            "clicked",
            lambda *_: self._launch_and_close(
                ["kitty", "--class", "stats-tui", "bash", f"{SCRIPTS_DIR}/stats/stats-tui.sh"]
            ),
        )
        btn_btop = Gtk.Button(label="󰄨  Open btop")
        btn_btop.add_css_class("action-btn")
        btn_btop.connect(
            "clicked",
            lambda *_: self._launch_and_close(["kitty", "--class", "btop", "btop"]),
        )
        foot.append(btn_tui)
        foot.append(btn_btop)
        root.append(foot)

        self.stack.add_named(root, "hwmon")

    def _make_stat_cell(self, parent_box, key_txt, val_txt):
        cell = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=3)
        cell.add_css_class("stat-cell")
        k = Gtk.Label(label=key_txt, xalign=0)
        k.add_css_class("stat-key")
        v = Gtk.Label(label=val_txt, xalign=0)
        v.add_css_class("stat-val")
        v.set_ellipsize(Pango.EllipsizeMode.END)
        cell.append(k)
        cell.append(v)
        parent_box.append(cell)
        return v

    def _set_bar_level(self, bar: Gtk.ProgressBar, pct: int, warn_at=75, crit_at=90):
        bar.set_fraction(max(0.0, min(1.0, pct / 100.0)))
        bar.remove_css_class("warn")
        bar.remove_css_class("crit")
        if pct >= crit_at:
            bar.add_css_class("crit")
        elif pct >= warn_at:
            bar.add_css_class("warn")

    def _update_hwmon_ui(self, d):
        if not self.alive:
            return
        self.lbl_cpu_val.set_text(f"{d['cpu_pct']}%  ·  {d['avg_ghz']:.2f} GHz")
        self._set_bar_level(self.bar_cpu, d["cpu_pct"], 70, 88)
        self.lbl_cpu_sub.set_text(f"Load {d['load_str']}   ·   PL1/2 {d['pl1']}W / {d['pl2']}W")

        self.lbl_mem_val.set_text(f"{d['used_gib']:.1f} / {d['total_gib']:.1f} GiB ({d['ram_pct']}%)")
        self._set_bar_level(self.bar_mem, d["ram_pct"], 75, 88)
        self.lbl_mem_sub.set_text(
            f"Avail {d['avail_gib']:.1f} GiB   ·   Swap {d['swap_used_gib']:.1f}/{d['swap_total_gib']:.1f} GiB"
        )

        self.lbl_pkg_temp.set_text(f"{d['pkg_temp']}°C ({d['core_spread']})")
        self.lbl_pkg_temp.remove_css_class("warn")
        self.lbl_pkg_temp.remove_css_class("crit")
        if d["pkg_temp"] >= 80:
            self.lbl_pkg_temp.add_css_class("crit")
        elif d["pkg_temp"] >= 65:
            self.lbl_pkg_temp.add_css_class("warn")

        self.lbl_nvme_temp.set_text(d["nvme_temp"])
        self.lbl_dgpu_state.set_text("D3cold (Off)" if d["dgpu"] == "D3cold" else d["dgpu"])

        self.lbl_fan_rpm.set_text(f"{d['fan_rpm']} RPM  ·  lvl {d['fan_lvl']}")
        for m, btn in self.fan_btns.items():
            if m == d["fan_mode"]:
                btn.add_css_class("active")
            else:
                btn.remove_css_class("active")

    def _bg_procs(self):
        rows = self.telemetry.read_top_procs()
        GLib.idle_add(self._apply_procs, rows)

    def _apply_procs(self, rows):
        if not self.alive:
            return False
        for i, lbl in enumerate(self.proc_labels):
            if i < len(rows):
                name, cpu_s, mem_s = rows[i]
                lbl.set_text(f"{name:<22} {cpu_s:>6}   {mem_s:>6}")
            else:
                lbl.set_text("")
        return False

    def _set_fan_mode(self, mode: str):
        for m, btn in self.fan_btns.items():
            if m == mode:
                btn.add_css_class("active")
            else:
                btn.remove_css_class("active")

        def worker():
            run_out(["bash", f"{SCRIPTS_DIR}/fan/fan-{mode}.sh"], timeout=3.0)
            GLib.idle_add(self.refresh_active_tab)

        threading.Thread(target=worker, daemon=True).start()

    # ===================== TAB 2: QUICK SETTINGS =====================
    def _build_quick_tab(self):
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)

        # Quick Toggle 2x2 Grid (Wi-Fi, Bluetooth, Microphone, Night Light)
        grid = Gtk.Grid(column_spacing=8, row_spacing=8)
        grid.set_column_homogeneous(True)

        self.tile_wifi = self._make_quick_tile(
            "󰤨  Wi-Fi",
            "Checking...",
            on_toggle=self._toggle_wifi,
            on_more=lambda: self._launch_and_close(
                ["kitty", "--class", "nmtui", "nmtui"]
            ),
        )
        self.tile_bt = self._make_quick_tile(
            "󰂯  Bluetooth",
            "Checking...",
            on_toggle=self._toggle_bt,
            on_more=lambda: self._launch_and_close(
                ["kitty", "--class", "bluetuith", "bluetuith"]
            ),
        )
        self.tile_mic = self._make_quick_tile(
            "󰍬  Microphone",
            "Ready",
            on_toggle=self._toggle_mic,
        )
        self.tile_night = self._make_quick_tile(
            "󰖔  Night Light",
            "Off",
            on_toggle=self._toggle_nightlight,
            on_more=self._step_nightlight,
            more_tip="Cycle color temperature (4500K → 4000K → 3400K)",
        )

        grid.attach(self.tile_wifi["wrap"], 0, 0, 1, 1)
        grid.attach(self.tile_bt["wrap"], 1, 0, 1, 1)
        grid.attach(self.tile_mic["wrap"], 0, 1, 1, 1)
        grid.attach(self.tile_night["wrap"], 1, 1, 1, 1)
        root.append(grid)

        # Volume & Brightness Sliders Section
        sliders_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        sliders_box.add_css_class("section-box")

        # Speaker Slider Row
        vol_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        self.btn_mute = Gtk.Button(label="󰕾")
        self.btn_mute.add_css_class("icon-btn")
        self.btn_mute.connect("clicked", lambda *_: self._toggle_speaker_mute())
        self.scale_vol = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 1)
        self.scale_vol.set_draw_value(False)
        self.scale_vol.set_hexpand(True)
        self.scale_vol.connect("value-changed", self._on_vol_slider)
        self.lbl_vol = Gtk.Label(label="100%", width_chars=5, xalign=1)
        self.lbl_vol.add_css_class("sub-label")
        btn_mixer = Gtk.Button(label="󰺢")
        btn_mixer.add_css_class("icon-btn")
        btn_mixer.set_tooltip_text("Open Wiremix Audio Mixer")
        btn_mixer.connect(
            "clicked",
            lambda *_: self._launch_and_close(
                ["kitty", "--class", "wiremix", "wiremix"]
            ),
        )
        vol_row.append(self.btn_mute)
        vol_row.append(self.scale_vol)
        vol_row.append(self.lbl_vol)
        vol_row.append(btn_mixer)
        sliders_box.append(vol_row)

        # Microphone Input Sensitivity Slider Row
        mic_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        self.btn_mic_mute = Gtk.Button(label="󰍬")
        self.btn_mic_mute.add_css_class("icon-btn")
        self.btn_mic_mute.set_tooltip_text("Toggle Microphone Mute")
        self.btn_mic_mute.connect("clicked", lambda *_: self._toggle_mic())
        self.scale_mic = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 1)
        self.scale_mic.set_draw_value(False)
        self.scale_mic.set_hexpand(True)
        self.scale_mic.connect("value-changed", self._on_mic_slider)
        self.lbl_mic = Gtk.Label(label="100%", width_chars=5, xalign=1)
        self.lbl_mic.add_css_class("sub-label")
        mic_row.append(self.btn_mic_mute)
        mic_row.append(self.scale_mic)
        mic_row.append(self.lbl_mic)
        sliders_box.append(mic_row)

        # Brightness Slider Row
        bri_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        bri_lbl_icon = Gtk.Button(label="󰃠")
        bri_lbl_icon.add_css_class("icon-btn")
        bri_lbl_icon.connect("clicked", lambda *_: self._step_brightness())
        self.scale_bri = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 5, 100, 1)
        self.scale_bri.set_draw_value(False)
        self.scale_bri.set_hexpand(True)
        self.scale_bri.connect("value-changed", self._on_bri_slider)
        self.lbl_bri = Gtk.Label(label="100%", width_chars=5, xalign=1)
        self.lbl_bri.add_css_class("sub-label")
        bri_row.append(bri_lbl_icon)
        bri_row.append(self.scale_bri)
        bri_row.append(self.lbl_bri)
        sliders_box.append(bri_row)

        # Quick Audio Output / Input Device Switcher Row
        route_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        route_row.set_homogeneous(True)
        self.btn_sink_cycle = Gtk.Button()
        self.btn_sink_cycle.add_css_class("dev-chip")
        self.lbl_sink_chip = Gtk.Label(label="󰓃  Speaker", xalign=0)
        self.lbl_sink_chip.set_ellipsize(Pango.EllipsizeMode.END)
        self.btn_sink_cycle.set_child(self.lbl_sink_chip)
        self.btn_sink_cycle.set_tooltip_text("Click to switch audio output device")
        self.btn_sink_cycle.connect("clicked", lambda *_: self._cycle_audio_device("sink"))

        self.btn_source_cycle = Gtk.Button()
        self.btn_source_cycle.add_css_class("dev-chip")
        self.lbl_source_chip = Gtk.Label(label="󰍬  Mic", xalign=0)
        self.lbl_source_chip.set_ellipsize(Pango.EllipsizeMode.END)
        self.btn_source_cycle.set_child(self.lbl_source_chip)
        self.btn_source_cycle.set_tooltip_text("Click to switch audio input device")
        self.btn_source_cycle.connect("clicked", lambda *_: self._cycle_audio_device("source"))

        route_row.append(self.btn_sink_cycle)
        route_row.append(self.btn_source_cycle)
        sliders_box.append(route_row)

        root.append(sliders_box)

        # Screen Cast / Thunderbolt Projection Segmented Control
        cast_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        cast_box.add_css_class("section-box")
        rc = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        tc = Gtk.Label(label="󰍹  Screen Cast", xalign=0)
        tc.add_css_class("section-title")
        tc.set_hexpand(True)
        self.lbl_cast_sub = Gtk.Label(label="No display · dGPU asleep", xalign=1)
        self.lbl_cast_sub.add_css_class("dim-label")
        self.lbl_cast_sub.set_ellipsize(Pango.EllipsizeMode.END)
        btn_detect = Gtk.Button(label="󰑐")
        btn_detect.add_css_class("mini-icon-btn")
        btn_detect.set_tooltip_text("Wake RTX A2000 & scan Thunderbolt ports")
        btn_detect.connect("clicked", lambda *_: self._detect_cast_displays())
        rc.append(tc)
        rc.append(self.lbl_cast_sub)
        rc.append(btn_detect)
        cast_box.append(rc)

        seg_cast = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=3)
        seg_cast.add_css_class("seg-bar")
        seg_cast.set_homogeneous(True)
        self.cast_btns = {}
        for mode, label, tip in [
            ("laptop", "󰌢 Laptop", "Laptop panel only (disable external displays & let dGPU sleep)"),
            ("mirror", "󰍺 Mirror", "Cast / duplicate laptop screen to Thunderbolt display"),
            ("extend", "󰍹 Extend", "Extend desktop across laptop and Thunderbolt display"),
            ("external", "󰶐 Docked", "Thunderbolt display only (turn off laptop panel)"),
        ]:
            b = Gtk.Button(label=label)
            b.add_css_class("seg-btn")
            b.set_tooltip_text(tip)
            b.connect("clicked", lambda _, m=mode: self._set_cast_mode(m))
            seg_cast.append(b)
            self.cast_btns[mode] = b
        cast_box.append(seg_cast)
        root.append(cast_box)

        # Media Player Strip (shown dynamically when media is active)
        self.media_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.media_box.add_css_class("section-box")
        self.lbl_media = Gtk.Label(label="No media", xalign=0)
        self.lbl_media.add_css_class("sub-label")
        self.lbl_media.set_hexpand(True)
        self.lbl_media.set_ellipsize(Pango.EllipsizeMode.END)
        b_prev = Gtk.Button(label="󰒮")
        b_prev.add_css_class("icon-btn")
        b_prev.connect("clicked", lambda *_: self._media_cmd("previous"))
        self.btn_play = Gtk.Button(label="󰐊")
        self.btn_play.add_css_class("icon-btn")
        self.btn_play.connect("clicked", lambda *_: self._media_cmd("play-pause"))
        b_next = Gtk.Button(label="󰒭")
        b_next.add_css_class("icon-btn")
        b_next.connect("clicked", lambda *_: self._media_cmd("next"))
        self.media_box.append(self.lbl_media)
        self.media_box.append(b_prev)
        self.media_box.append(self.btn_play)
        self.media_box.append(b_next)
        self.media_box.set_visible(False)
        root.append(self.media_box)

        self.stack.add_named(root, "quick")

    def _make_quick_tile(self, title: str, sub: str, on_toggle, on_more=None, more_tip=None):
        wrap = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        wrap.add_css_class("tile-wrap")

        btn_main = Gtk.Button()
        btn_main.add_css_class("tile-main")
        btn_main.set_hexpand(True)
        vbox = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=3)
        lbl_t = Gtk.Label(label=title, xalign=0)
        lbl_t.add_css_class("tile-title")
        lbl_s = Gtk.Label(label=sub, xalign=0)
        lbl_s.add_css_class("tile-sub")
        lbl_s.set_ellipsize(Pango.EllipsizeMode.END)
        vbox.append(lbl_t)
        vbox.append(lbl_s)
        btn_main.set_child(vbox)
        btn_main.connect("clicked", lambda *_: on_toggle())
        wrap.append(btn_main)

        if on_more is not None:
            btn_more = Gtk.Button(label="›")
            btn_more.add_css_class("tile-more")
            if more_tip:
                btn_more.set_tooltip_text(more_tip)
            btn_more.connect("clicked", lambda *_: on_more())
            wrap.append(btn_more)

        return {"wrap": wrap, "title": lbl_t, "sub": lbl_s}

    def _set_tile_state(self, tile, active: bool, sub_text: str, title_text: str = None):
        if active:
            tile["wrap"].add_css_class("active")
        else:
            tile["wrap"].remove_css_class("active")
        tile["sub"].set_text(sub_text)
        if title_text:
            tile["title"].set_text(title_text)

    def _bg_quick(self):
        state = self.telemetry.read_quick_state()
        GLib.idle_add(self._apply_quick, state)

    def _apply_quick(self, s):
        if not self.alive:
            return False
        self._set_tile_state(self.tile_wifi, s["wifi_on"], s["wifi_ssid"])
        self._set_tile_state(self.tile_bt, s["bt_on"], s["bt_sub"])
        self._set_tile_state(
            self.tile_mic,
            not s["mic_muted"],
            "Muted" if s["mic_muted"] else f"Ready ({s['mic_pct']}%)",
            "󰍭  Microphone" if s["mic_muted"] else "󰍬  Microphone",
        )
        self._set_tile_state(
            self.tile_night,
            s["night_on"],
            f"{s['night_temp']}K warm" if s["night_on"] else f"Off ({s['night_temp']}K)",
            "󰖔  Night Light",
        )

        self._audio_sinks = s.get("sinks", [])
        self._audio_sources = s.get("sources", [])
        self.lbl_sink_chip.set_text(f"󰓃  {s.get('active_sink', 'Speaker')}")
        if self._audio_sinks:
            sink_lines = [f"{'★' if x[3] else '•'} {x[1]}" for x in self._audio_sinks]
            self.btn_sink_cycle.set_tooltip_text("Click to cycle output:\n" + "\n".join(sink_lines))
        self.lbl_source_chip.set_text(f"󰍬  {s.get('active_source', 'Mic')}")
        if self._audio_sources:
            src_lines = [f"{'★' if x[3] else '•'} {x[1]}" for x in self._audio_sources]
            self.btn_source_cycle.set_tooltip_text("Click to cycle input:\n" + "\n".join(src_lines))

        self._updating_sliders = True
        now = time.monotonic()
        if now - self.last_vol_drag > 0.7:
            self.scale_vol.set_value(s["vol_pct"])
            self.lbl_vol.set_text("Mute" if s["vol_muted"] else f"{s['vol_pct']}%")
        if s["vol_muted"]:
            self.btn_mute.set_label("󰝟")
            self.btn_mute.add_css_class("muted")
        else:
            self.btn_mute.set_label("󰕾")
            self.btn_mute.remove_css_class("muted")

        if now - self.last_mic_drag > 0.7:
            self.scale_mic.set_value(s["mic_pct"])
            self.lbl_mic.set_text("Mute" if s["mic_muted"] else f"{s['mic_pct']}%")
        if s["mic_muted"]:
            self.btn_mic_mute.set_label("󰍭")
            self.btn_mic_mute.add_css_class("muted")
        else:
            self.btn_mic_mute.set_label("󰍬")
            self.btn_mic_mute.remove_css_class("muted")

        if now - self.last_bri_drag > 0.7:
            self.scale_bri.set_value(s["bri_pct"])
            self.lbl_bri.set_text(f"{s['bri_pct']}%")
        self._updating_sliders = False

        if not self._cast_busy:
            self.lbl_cast_sub.set_text(s["cast_detail"])
            for m, btn in self.cast_btns.items():
                if m == s["cast_mode"]:
                    btn.add_css_class("active")
                else:
                    btn.remove_css_class("active")

        self.media_box.set_visible(s["media_active"])
        if s["media_active"]:
            self.lbl_media.set_text(s["media_title"])
            self.btn_play.set_label("󰏤" if s["media_playing"] else "󰐊")
        return False

    def _on_vol_slider(self, scale):
        if self._updating_sliders:
            return
        val = int(round(scale.get_value()))
        self.last_vol_drag = time.monotonic()
        self.lbl_vol.set_text(f"{val}%")
        self._pending_vol = val
        if self._vol_timer is None:
            self._vol_timer = GLib.timeout_add(35, self._flush_vol)

    def _flush_vol(self):
        self._vol_timer = None
        val = self._pending_vol
        if val is not None:
            threading.Thread(
                target=lambda: run_out(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{val}%"], 0.5),
                daemon=True,
            ).start()
        return False

    def _on_mic_slider(self, scale):
        if self._updating_sliders:
            return
        val = int(round(scale.get_value()))
        self.last_mic_drag = time.monotonic()
        self.lbl_mic.set_text(f"{val}%")
        if self.tile_mic["wrap"].has_css_class("active"):
            self.tile_mic["sub"].set_text(f"Ready ({val}%)")
        self._pending_mic = val
        if self._mic_timer is None:
            self._mic_timer = GLib.timeout_add(35, self._flush_mic)

    def _flush_mic(self):
        self._mic_timer = None
        val = self._pending_mic
        if val is not None:
            threading.Thread(
                target=lambda: run_out(["wpctl", "set-volume", "@DEFAULT_AUDIO_SOURCE@", f"{val}%"], 0.5),
                daemon=True,
            ).start()
        return False

    def _on_bri_slider(self, scale):
        if self._updating_sliders:
            return
        val = max(5, int(round(scale.get_value())))
        self.last_bri_drag = time.monotonic()
        self.lbl_bri.set_text(f"{val}%")
        self._pending_bri = val
        if self._bri_timer is None:
            self._bri_timer = GLib.timeout_add(35, self._flush_bri)

    def _flush_bri(self):
        self._bri_timer = None
        val = self._pending_bri
        if val is not None:
            threading.Thread(
                target=lambda: run_out(["brightnessctl", "set", f"{val}%"], 0.5),
                daemon=True,
            ).start()
        return False

    def _step_brightness(self):
        cur = int(round(self.scale_bri.get_value()))
        nxt = 25 if cur >= 95 else min(100, ((cur // 25) + 1) * 25)
        self.scale_bri.set_value(nxt)

    def _toggle_speaker_mute(self):
        def worker():
            run_out(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"], 0.5)
            self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    def _toggle_mic(self):
        def worker():
            run_out(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"], 0.5)
            self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    def _toggle_nightlight(self):
        def worker():
            run_out(["bash", f"{SCRIPTS_DIR}/display/nightlight.sh", "toggle"], 1.5)
            self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    def _step_nightlight(self):
        def worker():
            run_out(["bash", f"{SCRIPTS_DIR}/display/nightlight.sh", "step"], 1.5)
            self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    def _cycle_audio_device(self, kind: str):
        devs = self._audio_sinks if kind == "sink" else self._audio_sources
        if len(devs) < 2:
            return
        cur_idx = next((i for i, d in enumerate(devs) if d[3]), 0)
        nxt = devs[(cur_idx + 1) % len(devs)]
        nxt_id, _full, nxt_short, _ = nxt
        if kind == "sink":
            self.lbl_sink_chip.set_text(f"󰓃  {nxt_short}")
        else:
            self.lbl_source_chip.set_text(f"󰍬  {nxt_short}")

        def worker():
            run_out(["wpctl", "set-default", str(nxt_id)], 0.6)
            lbl = "Audio Output" if kind == "sink" else "Audio Input"
            run_out(["hyprctl", "notify", "1", "2000", "rgb(ffd866)", f"{lbl}: {nxt_short}"], 0.5)
            self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    def _toggle_wifi(self):
        def worker():
            run_out(["rfkill", "toggle", "wifi"], 0.8)
            time.sleep(0.25)
            self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    def _toggle_bt(self):
        is_active = self.tile_bt["wrap"].has_css_class("active")

        def worker():
            if is_active:
                run_out(["bluetoothctl", "power", "off"], 1.0)
                run_out(["rfkill", "block", "bluetooth"], 0.8)
            else:
                run_out(["rfkill", "unblock", "bluetooth"], 0.8)
                time.sleep(0.2)
                run_out(["bluetoothctl", "power", "on"], 1.2)
            self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    def _set_cast_mode(self, mode: str):
        if self._cast_busy:
            return
        self._cast_busy = True
        for m, btn in self.cast_btns.items():
            if m == mode:
                btn.add_css_class("active")
            else:
                btn.remove_css_class("active")
        self.lbl_cast_sub.set_text("Applying..." if mode == "laptop" else "Scanning Thunderbolt...")

        def worker():
            try:
                run_out(["bash", f"{SCRIPTS_DIR}/display/display-cast.sh", mode], timeout=6.0)
            finally:
                self._cast_busy = False
                self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    def _detect_cast_displays(self):
        if self._cast_busy:
            return
        self._cast_busy = True
        self.lbl_cast_sub.set_text("Waking dGPU & scanning...")

        def worker():
            try:
                run_out(["bash", f"{SCRIPTS_DIR}/display/display-cast.sh", "detect"], timeout=6.0)
            finally:
                self._cast_busy = False
                self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    def _media_cmd(self, action: str):
        def worker():
            run_out(["playerctl", action], 0.6)
            time.sleep(0.15)
            self._bg_quick()

        threading.Thread(target=worker, daemon=True).start()

    # ===================== TAB 3: PRIVACY =====================
    def _make_segments(self, choices, on_pick):
        bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=3)
        bar.add_css_class("seg-bar")
        bar.set_homogeneous(True)
        bar.set_hexpand(True)
        btns = {}
        for key, label, tip in choices:
            b = Gtk.Button(label=label)
            b.add_css_class("seg-btn")
            b.set_tooltip_text(tip)
            b.connect("clicked", lambda _, k=key: on_pick(k))
            bar.append(b)
            btns[key] = b
        return bar, btns

    def _mark_segment(self, btns, active):
        for key, btn in btns.items():
            if key == active:
                btn.add_css_class("active")
            else:
                btn.remove_css_class("active")

    def _make_text(self, css, text="", wrap=True):
        lbl = Gtk.Label(label=text, xalign=0)
        lbl.add_css_class(css)
        if wrap:
            lbl.set_wrap(True)
            lbl.set_max_width_chars(1)  # wrap at the card's width instead of widening it
            lbl.set_hexpand(True)
        return lbl

    def _build_privacy_tab(self):
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)

        verdict = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        verdict.add_css_class("section-box")
        self.lbl_verdict = self._make_text("verdict", "...")
        self.lbl_path = self._make_text("sub-label")
        verdict.append(self.lbl_verdict)
        verdict.append(self.lbl_path)
        root.append(verdict)

        self.party_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=9)
        self.party_box.add_css_class("section-box")
        root.append(self.party_box)

        way = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        way.add_css_class("section-box")
        routes = [
            ("direct", "󰖩 Direct", "No tunnel"),
            ("rig", "󰈆 TS exit", "tailscale set --exit-node=rig"),
            ("warp", "󰅠 WARP", "wg-quick full tunnel on warp0"),
        ]
        for title, choices, attr in [
            ("Egress", routes, "route_btns"),
            (
                "Tor",
                [
                    ("off", "Off", "No Tor"),
                    ("on", "󰒃 On", "Transparent proxy to TransPort 9040, inside whatever Egress says. UDP rejected"),
                ],
                "tor_btns",
            ),
            (
                "DNS",
                [
                    ("doh", "DoH 1.1.1.1", "dnscrypt-proxy on 127.0.0.1:53 → Cloudflare, TCP 443"),
                    ("plain", "DHCP", "Resolver from the DHCP lease, cleartext UDP 53. For captive portals"),
                ],
                "dns_btns",
            ),
            (
                "Lock ≥",
                [
                    ("off", "Off", "No lock. Captive portals need this"),
                    ("tls", "TLS", "nft reject outside a tunnel: DNS 53, HTTP 80, FTP, Telnet, SMTP, POP3, IMAP, LDAP"),
                    ("tunnel", "Tunnel", "nft reject unless WireGuard or Tor: TS exit, WARP, Tor"),
                    ("mullvad", "Mullvad", "TS exit → Mullvad or Tor. DSCP-marked, the rig rejects it outside mullvad0"),
                    ("tor", "Tor", "nft reject unless skuid tor. The tailnet stays up"),
                ],
                "lock_btns",
            ),
        ]:
            row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            lbl = Gtk.Label(label=title, width_chars=6, xalign=0)
            lbl.add_css_class("behavior-label")
            pick = {
                "route_btns": self._set_route,
                "tor_btns": self._set_tor,
                "dns_btns": self._set_dns,
                "lock_btns": self._set_lock,
            }[attr]
            bar, btns = self._make_segments(choices, pick)
            setattr(self, attr, btns)
            if attr == "lock_btns":
                bar.add_css_class("tight")
            row.append(lbl)
            row.append(bar)
            if attr == "tor_btns":
                tip = "nft reject for skuid tor outside WARP and TS exit → Mullvad. Brings up the TS exit if Tor has no tunnel"
                bar, self.tor_lock_btns = self._make_segments([("on", "󰌾 Tunnel only", tip)], self._toggle_tor_lock)
                row.append(bar)
            way.append(row)
        root.append(way)

        rig_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=5)
        rig_box.add_css_class("section-box")
        rig_box.append(self._make_text("section-title", "󰒋  Rig egress"))
        self.rig_rows = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        self.rig_rows.append(self._make_text("note", "ssh rig..."))
        rig_box.append(self.rig_rows)
        root.append(rig_box)

        self.stack.add_named(root, "privacy")

    def _clear(self, box):
        while (child := box.get_first_child()) is not None:
            box.remove(child)

    def _refresh_privacy(self):
        if not self._privacy_busy:
            self._privacy_busy = True
            threading.Thread(target=self._bg_privacy, daemon=True).start()
        if time.monotonic() - self._rig_asked > 60:
            self._rig_asked = time.monotonic()
            threading.Thread(
                target=lambda: GLib.idle_add(self._apply_rig, who_knows.rig()), daemon=True
            ).start()

    def _bg_privacy(self):
        try:
            facts = who_knows.facts(max_age=60)
            GLib.idle_add(self._apply_privacy, facts, who_knows.describe(facts))
        finally:
            self._privacy_busy = False

    def _apply_privacy(self, facts, view):
        if not self.alive or self._switching:
            return False
        self._mark_segment(self.route_btns, facts.route)
        self._mark_segment(self.dns_btns, facts.dns)
        self._mark_segment(self.tor_btns, "on" if facts.tor else "off")
        self._mark_segment(self.tor_lock_btns, "on" if facts.tor_lock else None)
        self._mark_segment(self.lock_btns, facts.lock)
        for btns, what in (
            (self.route_btns, lambda key: (key,)),
            (self.tor_btns, lambda key: ("tor", key)),
            (self.dns_btns, lambda key: ("dns", self.DNS_NAMES[key])),
        ):
            for key, btn in btns.items():
                btn.set_sensitive(not who_knows.refused(facts, *what(key)))
        if view == self._privacy_shown:
            return False
        self._privacy_shown = view

        self.lbl_verdict.set_text(view.headline)
        for level in ("hidden", "seen", "alarm"):
            self.lbl_verdict.remove_css_class(level)
        self.lbl_verdict.add_css_class(view.level)
        self.lbl_path.set_text("  →  ".join(view.path))

        self._clear(self.party_box)
        self.party_box.set_visible(bool(view.parties))
        head = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        title = self._make_text("section-title", "Visibility", wrap=False)
        title.set_hexpand(True)
        head.append(title)
        for col in ("src", "dst"):
            head.append(self._make_column("note", col))
        self.party_box.append(head)
        for party in view.parties:
            row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
            if party.watches:
                row.add_css_class("watches")
            words = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=1)
            words.append(self._make_text("party", party.name))
            words.append(self._make_text("note", party.text))
            row.append(words)
            for amount in (party.you, party.sites):
                dot = self._make_column("dot", who_knows.DOTS[amount])
                dot.add_css_class(("none", "part", "all")[amount])
                row.append(dot)
            self.party_box.append(row)
        self.party_box.append(
            self._make_text(
                "note",
                "L7 payload: TLS to origin (or Cloudflare proxy)",
            )
        )
        return False

    def _make_column(self, css, text):
        lbl = Gtk.Label(label=text)
        lbl.add_css_class(css)
        lbl.set_size_request(46, -1)
        lbl.set_valign(Gtk.Align.CENTER)
        return lbl

    def _apply_rig(self, lines):
        if not self.alive:
            return False
        self._clear(self.rig_rows)
        for what, text, level in lines:
            row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            lbl = Gtk.Label(label=what, width_chars=9, xalign=0)
            lbl.set_valign(Gtk.Align.START)
            lbl.add_css_class("behavior-label")
            row.append(lbl)
            words = self._make_text("rig-line", text)
            words.add_css_class(level)
            row.append(words)
            self.rig_rows.append(row)
        return False

    def _switch(self, btns, key, *args):
        """Runs route.sh. Until it's done the panel says so, and nothing older is shown over it."""
        if self._switching:
            return
        self._switching = True
        self._mark_segment(btns, key)
        self.lbl_verdict.set_text("Switching...")

        def worker():
            run_out(["bash", f"{SCRIPTS_DIR}/privacy/route.sh", *args], timeout=60.0)
            GLib.idle_add(done)

        def done():
            self._switching = False
            self._privacy_shown = None
            self._rig_asked = 0.0
            self.refresh_active_tab()
            return False

        threading.Thread(target=worker, daemon=True).start()

    def _set_route(self, route: str):
        self._switch(self.route_btns, route, route)

    # Facts.dns -> route.sh's word for it
    DNS_NAMES = {"doh": "doh", "plain": "network"}

    def _set_dns(self, dns: str):
        self._switch(self.dns_btns, dns, "dns", self.DNS_NAMES[dns])

    def _set_tor(self, on: str):
        self._switch(self.tor_btns, on, "tor", on)

    def _toggle_tor_lock(self, _key):
        on = self.tor_lock_btns["on"].has_css_class("active")
        self._switch(self.tor_lock_btns, None if on else "on", "tor-lock", "off" if on else "on")

    def _set_lock(self, lock: str):
        self._switch(self.lock_btns, lock, "lock", lock)

    # ===================== TAB 4: RIG =====================
    # rig-config's settings, as they're called here: section -> (name there, label, {value: label}, tip)
    RIG_ROWS = [
        (
            "󰖂  VPN",
            [
                ("vpn-mode", "Scope", {"off": "Off", "torrents": "Torrents", "all": "All"}, "What's routed into mullvad0. Kill switch: unreachable default"),
                ("vpn-city", "City", {"us-chi": "Chicago", "us-det": "Detroit", "ca-tor": "Toronto", "us-nyc": "New York", "ch-zrh": "Zürich"}, "Mullvad relay city. RTT from home: 18, 28, 30, 45, 136 ms"),
                ("vpn-exit-node", "TS exit", {"on": "→ VPN", "off": "→ ISP"}, "Egress for tailnet devices using the rig as exit node. A VPN IP can get work accounts locked"),
            ],
        ),
        (
            "󰓅  Limits",
            [
                ("gpu-watts", "GPU", {"450": "450 W", "350": "350 W", "250": "250 W"}, "nvidia-smi -pl, reapplied at boot"),
                ("gpu-for", "VRAM", {"shared": "Shared", "reserved": "Reserve 3 h"}, "gpu reserve: stops Ollama and queued jobs"),
                ("cpu-boost", "Boost", {"on": "On", "off": "Off"}, "cpufreq/boost. Off: base clock, much cooler"),
                ("dev-cores", "dev", {"10": "10 thr", "6": "6 thr", "3": "3 thr"}, "CPUQuota of dev's slice, of 16 threads"),
            ],
        ),
        (
            "󰒍  Services",
            [
                ("torrents", "Torrents", {"on": "On", "off": "Off"}, "qbittorrent.service"),
                ("jellyfin", "Jellyfin", {"on": "On", "off": "Off"}, "jellyfin.service"),
                ("public-site", "Site", {"on": "Public", "off": "Tailnet only"}, "cloudflared-rig.service. Off: visitors get the edge's last copy"),
            ],
        ),
    ]

    def _build_rig_tab(self):
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)

        cells = Gtk.Grid(column_spacing=8, row_spacing=8)
        cells.set_column_homogeneous(True)
        self.rig_cells = {}
        for n, (key, label) in enumerate(
            [("cpu", "CPU"), ("gpu", "GPU"), ("vram", "VRAM"), ("disks", "/ · hdd · games"), ("up", "Uptime"), ("failed", "Failed units")]
        ):
            slot = Gtk.Box()
            self.rig_cells[key] = self._make_stat_cell(slot, label, "--")
            slot.get_first_child().set_hexpand(True)
            cells.attach(slot, n % 3, n // 3, 1, 1)
        root.append(cells)

        self.rig_btns = {}
        for title, rows in self.RIG_ROWS:
            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=5)
            box.add_css_class("section-box")
            head = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            name = self._make_text("section-title", title, wrap=False)
            name.set_hexpand(True)
            head.append(name)
            box.append(head)
            if "VPN" in title:
                self.lbl_rig_vpn = Gtk.Label(label="", xalign=1)
                self.lbl_rig_vpn.add_css_class("note")
                head.append(self.lbl_rig_vpn)
                self.btn_rig_login = Gtk.Button(label="Enroll")
                self.btn_rig_login.add_css_class("mini-icon-btn")
                self.btn_rig_login.set_tooltip_text("rig-vpn login: asks for the Mullvad account number, registers a WireGuard key")
                self.btn_rig_login.set_visible(False)
                self.btn_rig_login.connect("clicked", lambda *_: self._launch_and_close(the_rig.LOGIN))
                head.append(self.btn_rig_login)
            for key, label, values, tip in rows:
                row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
                lbl = Gtk.Label(label=label, width_chars=8, xalign=0)
                lbl.add_css_class("behavior-label")
                bar, btns = self._make_segments(
                    [(value, text, tip) for value, text in values.items()],
                    lambda value, k=key: self._set_rig(k, value),
                )
                bar.add_css_class("tight")
                self.rig_btns[key] = btns
                row.append(lbl)
                row.append(bar)
                box.append(row)
            root.append(box)

        self.lbl_rig_note = self._make_text("note")
        self.lbl_rig_note.set_visible(False)
        root.append(self.lbl_rig_note)

        foot = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        foot.set_homogeneous(True)
        for label, tip, cmd in [
            ("󰆍 SSH", "ssh rig", ["kitty", "--class", "rig", "ssh", "rig"]),
            ("󰄨 Status", "peckhamr.com/status", ["xdg-open", "https://peckhamr.com/status"]),
        ]:
            b = Gtk.Button(label=label)
            b.add_css_class("power-act-btn")
            b.set_tooltip_text(tip)
            b.connect("clicked", lambda _, c=cmd: self._launch_and_close(c))
            foot.append(b)
        for act, label, tip in [
            ("rig-reboot", "󰜉 Reboot", "systemctl reboot. Twice within 4 s"),
            ("rig-windows", "󰖳 Windows", "efibootmgr --bootnext, then reboot. Once: the next boot is NixOS. Twice within 4 s"),
        ]:
            b = Gtk.Button(label=label)
            b.add_css_class("power-act-btn")
            b.add_css_class("danger")
            b.set_tooltip_text(tip)
            b.connect("clicked", lambda _, a=act: self._on_power_action(a))
            foot.append(b)
            self._rig_acts = getattr(self, "_rig_acts", {}) | {act: (b, label)}
        root.append(foot)
        self.stack.add_named(root, "rig")

    def _refresh_rig(self):
        if self._rig_busy or self._rig_changing:
            return
        self._rig_busy = True

        def worker():
            state = the_rig.ask()
            self._rig_busy = False
            GLib.idle_add(self._apply_rig_state, state)

        threading.Thread(target=worker, daemon=True).start()

    def _apply_rig_state(self, state):
        if not self.alive or self._rig_changing:
            return False
        for btns in self.rig_btns.values():
            for btn in btns.values():
                btn.set_sensitive(state is not None)
        if state is None:
            self._rig_note("rig offline")
            return False
        h, vpn = state["health"], state["vpn"]
        text = {
            "cpu": f"{h['cpu_c']} °C · {h['load']}",
            "gpu": f"{h['gpu_c']} °C · {h['gpu_w']} W",
            "vram": f"{h['vram'][0] / 1024:.1f} / {h['vram'][1] / 1024:.0f} GiB" if h["vram"] else "--",
            "disks": " · ".join(f"{used}%" for _name, used in h["disks"]),
            "up": the_rig.up_for(h["up_s"]),
            "failed": ", ".join(u.removesuffix(".service") for u in h["failed"]) or "none",
        }
        bad = {
            "cpu": (h["cpu_c"] or 0) >= the_rig.HOT_CPU,
            "gpu": (h["gpu_c"] or 0) >= the_rig.HOT_GPU,
            "disks": any(used >= the_rig.FULL_DISK for _name, used in h["disks"]),
            "failed": bool(h["failed"]),
        }
        for key, lbl in self.rig_cells.items():
            lbl.set_text(text[key])
            if bad.get(key):
                lbl.add_css_class("crit")
            else:
                lbl.remove_css_class("crit")
        for key, btns in self.rig_btns.items():
            self._mark_segment(btns, state["settings"].get(key, {}).get("value"))
        self.lbl_rig_vpn.set_text(the_rig.vpn_line(vpn))
        self.btn_rig_login.set_visible(not vpn.get("ready"))
        for btn in self.rig_btns["vpn-mode"].values():
            btn.set_sensitive(bool(vpn.get("ready")))
        return False

    def _rig_note(self, text):
        self.lbl_rig_note.set_text(text)
        self.lbl_rig_note.set_visible(bool(text))

    def _set_rig(self, name: str, value: str):
        if self._rig_changing:
            return
        self._rig_changing = True
        self._mark_segment(self.rig_btns[name], value)
        self._rig_note(f"rig-config set {name} {value} ...")

        def worker():
            wrong = the_rig.change(name, value)
            run_out(["pkill", "-x", "-RTMIN+13", r"(\.waybar-wrapped|waybar)"], timeout=0.4)
            GLib.idle_add(done, wrong)

        def done(wrong):
            self._rig_changing = False
            self._rig_asked = 0.0
            if self.alive:
                self._rig_note(wrong)
                self._refresh_rig()
            return False

        threading.Thread(target=worker, daemon=True).start()

    # ===================== TAB 5: LID & SCREEN =====================
    def _build_screen_tab(self):
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        screen_bar, self.screen_btns = self._make_segments(
            [
                ("auto", "󰾪  Auto Lock", "hypridle timeouts (desktop/lock.nix)"),
                ("awake", "󰈈  Stay Awake", "systemd-inhibit --what=idle"),
            ],
            self._set_screen_mode,
        )
        lid_bar, self.lid_btns = self._make_segments(
            [
                ("suspend", "󰤄  Suspend", "logind default"),
                ("keep", "󰌢  Keep On", "systemd-inhibit --what=handle-lid-switch:sleep"),
            ],
            self._set_lid_mode,
        )
        self.lbl_screen_sub = self._make_text("note")
        self.lbl_lid_sub = self._make_text("note")
        for title, bar, sub in [
            ("󰍹  Idle", screen_bar, self.lbl_screen_sub),
            ("󰌢  Lid switch", lid_bar, self.lbl_lid_sub),
        ]:
            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            box.add_css_class("section-box")
            box.append(self._make_text("section-title", title))
            box.append(bar)
            box.append(sub)
            root.append(box)
        self.stack.add_named(root, "screen")

    def _apply_lid_screen_labels(self, screen_mode: str, lid_mode: str):
        self._mark_segment(self.screen_btns, screen_mode)
        self._mark_segment(self.lid_btns, lid_mode)
        self.lbl_screen_sub.set_text(
            "Idle inhibitor held · no dim, no lock"
            if screen_mode == "awake"
            else "Dim 2.5 min · lock 5 min · backlight off 5.5 min · no suspend"
        )
        self.lbl_lid_sub.set_text(
            "handle-lid-switch + sleep inhibitor held"
            if lid_mode == "keep"
            else "Lock, then suspend"
        )

    def _set_screen_mode(self, mode: str):
        cur_lid = "keep" if self.lid_btns["keep"].has_css_class("active") else "suspend"
        self._apply_lid_screen_labels(mode, cur_lid)

        def worker():
            # screen-awake.sh signals Waybar and sends the notification itself.
            run_out(["bash", f"{SCRIPTS_DIR}/power/screen-awake.sh", mode], 2.0)
            GLib.idle_add(self.refresh_active_tab)

        threading.Thread(target=worker, daemon=True).start()

    def _set_lid_mode(self, mode: str):
        cur_scr = "awake" if self.screen_btns["awake"].has_css_class("active") else "auto"
        self._apply_lid_screen_labels(cur_scr, mode)

        def worker():
            run_out(["bash", f"{SCRIPTS_DIR}/power/lid-inhibit.sh", mode], timeout=3.0)
            GLib.idle_add(self.refresh_active_tab)

        threading.Thread(target=worker, daemon=True).start()

    # ===================== TAB 6: POWER & BATTERY =====================
    def _build_power_tab(self):
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)

        # Battery Hero Box
        bat_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        bat_box.add_css_class("section-box")
        rb = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        self.lbl_bat_title = Gtk.Label(label="󰁹  Battery", xalign=0)
        self.lbl_bat_title.add_css_class("section-title")
        self.lbl_bat_title.set_hexpand(True)
        self.lbl_bat_draw = Gtk.Label(label="0.0 W", xalign=1)
        self.lbl_bat_draw.add_css_class("section-value")
        rb.append(self.lbl_bat_title)
        rb.append(self.lbl_bat_draw)
        self.bar_bat = Gtk.ProgressBar()
        self.lbl_bat_sub = Gtk.Label(label="Health --%  ·  Cycles --", xalign=0)
        self.lbl_bat_sub.add_css_class("dim-label")
        bat_box.append(rb)
        bat_box.append(self.bar_bat)
        bat_box.append(self.lbl_bat_sub)

        # Battery Charge Cap Toggle (85% Conservation vs 100% Full)
        cap_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        lbl_cap = Gtk.Label(label="Charge Cap", width_chars=9, xalign=0)
        lbl_cap.add_css_class("behavior-label")
        seg_cap = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=3)
        seg_cap.add_css_class("seg-bar")
        seg_cap.set_homogeneous(True)
        seg_cap.set_hexpand(True)
        self.cap_btns = {}
        for mode, label, tip in [
            ("conservation", "󰌪  85% Eco", "Stop charging at 85% (starts at 75%) to protect battery lifespan"),
            ("full", "󰚥  100% Full", "Charge to 100% before heading out for a long day"),
        ]:
            b = Gtk.Button(label=label)
            b.add_css_class("seg-btn")
            b.set_tooltip_text(tip)
            b.connect("clicked", lambda _, m=mode: self._set_charge_cap(m))
            seg_cap.append(b)
            self.cap_btns[mode] = b
        cap_row.append(lbl_cap)
        cap_row.append(seg_cap)
        bat_box.append(cap_row)
        root.append(bat_box)

        # Power Profile Segmented Box
        prof_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        prof_box.add_css_class("section-box")
        rp = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        tp = Gtk.Label(label="󰾆  Power Profile", xalign=0)
        tp.add_css_class("section-title")
        tp.set_hexpand(True)
        self.lbl_acpi_prof = Gtk.Label(label="ACPI: balanced", xalign=1)
        self.lbl_acpi_prof.add_css_class("dim-label")
        rp.append(tp)
        rp.append(self.lbl_acpi_prof)
        prof_box.append(rp)

        seg_pwr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=3)
        seg_pwr.add_css_class("seg-bar")
        seg_pwr.set_homogeneous(True)
        self.pwr_btns = {}
        for mode, label in [
            ("saver", "󰾆  Saver"),
            ("balanced", "󰾅  Balanced"),
            ("performance", "󰓅  Perf"),
        ]:
            b = Gtk.Button(label=label)
            b.add_css_class("seg-btn")
            b.connect("clicked", lambda _, m=mode: self._set_power_mode(m))
            seg_pwr.append(b)
            self.pwr_btns[mode] = b
        prof_box.append(seg_pwr)
        root.append(prof_box)

        # Active Optimizations Grid (reusing battery-changes.sh sysfs parameters)
        opt_grid = Gtk.Grid(column_spacing=8, row_spacing=8)
        opt_grid.set_column_homogeneous(True)
        self.opt_cells = {}
        specs = [
            ("hz", "Panel Refresh", 0, 0),
            ("turbo", "Turbo Boost", 1, 0),
            ("rapl", "RAPL PL1/PL2", 0, 1),
            ("epp", "CPU EPP", 1, 1),
            ("aspm", "PCIe ASPM", 0, 2),
            ("dgpu", "dGPU State", 1, 2),
        ]
        for key, label, col, row in specs:
            cell = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=3)
            cell.add_css_class("stat-cell")
            k = Gtk.Label(label=label, xalign=0)
            k.add_css_class("stat-key")
            v = Gtk.Label(label="--", xalign=0)
            v.add_css_class("stat-val")
            v.set_ellipsize(Pango.EllipsizeMode.END)
            cell.append(k)
            cell.append(v)
            opt_grid.attach(cell, col, row, 1, 1)
            self.opt_cells[key] = v
        root.append(opt_grid)

        # Footer TUI Launcher
        btn_ptui = Gtk.Button(label="󰌪  Open Full Power Optimizations TUI")
        btn_ptui.add_css_class("action-btn")
        btn_ptui.connect(
            "clicked",
            lambda *_: self._launch_and_close(
                [
                    "kitty",
                    "--class",
                    "battery-changes",
                    "bash",
                    f"{SCRIPTS_DIR}/power/battery-changes.sh",
                    "--interactive",
                ]
            ),
        )
        root.append(btn_ptui)

        # Compact Power Actions Strip (Lock, Suspend, Reboot, Power Off with 2-click confirm)
        act_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        act_row.set_homogeneous(True)
        self.power_act_btns = {}
        self.power_act_labels = {
            "lock": "󰌾 Lock",
            "suspend": "󰤄 Suspend",
            "reboot": "󰜉 Reboot",
            "poweroff": "󰐥 Power Off",
        }
        for act, tip, is_danger in [
            ("lock", "Lock screen immediately", False),
            ("suspend", "Suspend system to RAM", False),
            ("reboot", "Click twice within 4s to reboot", True),
            ("poweroff", "Click twice within 4s to power off", True),
        ]:
            b = Gtk.Button(label=self.power_act_labels[act])
            b.add_css_class("power-act-btn")
            if is_danger:
                b.add_css_class("danger")
            b.set_tooltip_text(tip)
            b.connect("clicked", lambda _, a=act: self._on_power_action(a))
            act_row.append(b)
            self.power_act_btns[act] = b
        root.append(act_row)

        self.stack.add_named(root, "power")

    def _update_power_ui(self, d):
        if not self.alive:
            return
        src = "AC" if d["ac"] == 1 else "BAT"
        sign = "+" if d["status"] == "Charging" else ("-" if d["status"] == "Discharging" else "")
        self.lbl_bat_title.set_text(f"{'󰚥' if d['ac'] == 1 else '󰁹'}  {d['cap']}%  ·  {d['status']}")
        self.lbl_bat_draw.set_text(f"{src}  ·  {sign}{d['power_w']:.1f} W")

        self.bar_bat.set_fraction(max(0.0, min(1.0, d["cap"] / 100.0)))
        self.bar_bat.remove_css_class("warn")
        self.bar_bat.remove_css_class("crit")
        self.bar_bat.remove_css_class("good")
        if d["status"] == "Charging":
            self.bar_bat.add_css_class("good")
        elif d["cap"] <= 15:
            self.bar_bat.add_css_class("crit")
        elif d["cap"] <= 30:
            self.bar_bat.add_css_class("warn")

        parts = []
        if d["eta_str"]:
            parts.append(d["eta_str"])
        parts.append(f"Health {d['health']}%")
        parts.append(f"Cycles {d['cycles']}")
        if d["stop_thr"] < 100:
            parts.append(f"Cap {d['stop_thr']}%")
        self.lbl_bat_sub.set_text("  ·  ".join(parts))

        cap_mode = "conservation" if d["stop_thr"] < 95 else "full"
        for m, btn in self.cap_btns.items():
            if m == cap_mode:
                btn.add_css_class("active")
            else:
                btn.remove_css_class("active")

        self.lbl_acpi_prof.set_text(f"ACPI: {d['acpi_prof']}")
        for m, btn in self.pwr_btns.items():
            if m == d["mode"]:
                btn.add_css_class("active")
            else:
                btn.remove_css_class("active")

        for k, lbl in self.opt_cells.items():
            lbl.set_text(str(d.get(k, "--")))

    def _set_charge_cap(self, mode: str):
        for m, btn in self.cap_btns.items():
            if m == mode:
                btn.add_css_class("active")
            else:
                btn.remove_css_class("active")

        def worker():
            run_out(["bash", f"{SCRIPTS_DIR}/power/charge-cap.sh", mode], timeout=3.0)
            GLib.idle_add(self.refresh_active_tab)

        threading.Thread(target=worker, daemon=True).start()

    def _disarm_power_action(self):
        if self._arm_timer_id:
            GLib.source_remove(self._arm_timer_id)
            self._arm_timer_id = None
        if self._armed_power_action:
            btn, label = self._power_btn(self._armed_power_action)
            btn.remove_css_class("armed")
            btn.set_label(label)
        self._armed_power_action = None
        return False

    def _power_btn(self, action: str):
        return self._rig_acts.get(action) or (self.power_act_btns[action], self.power_act_labels[action])

    def _on_power_action(self, action: str):
        if action == "lock":
            self._disarm_power_action()
            self._launch_and_close(["loginctl", "lock-session"])
            return
        if action == "suspend":
            self._disarm_power_action()
            self._launch_and_close(["systemctl", "suspend"])
            return
        if action in ("reboot", "poweroff", "rig-reboot", "rig-windows"):
            if self._armed_power_action == action:
                self._disarm_power_action()
                if action.startswith("rig-"):
                    threading.Thread(target=the_rig.do, args=(action.removeprefix("rig-"),), daemon=True).start()
                    self._rig_note(f"rig-config do {action.removeprefix('rig-')}")
                else:
                    self._launch_and_close(["systemctl", action])
                return
            self._disarm_power_action()
            self._armed_power_action = action
            btn, _label = self._power_btn(action)
            btn.add_css_class("armed")
            btn.set_label("Confirm?")
            self._arm_timer_id = GLib.timeout_add_seconds(4, self._disarm_power_action)

    def _set_power_mode(self, mode: str):
        for m, btn in self.pwr_btns.items():
            if m == mode:
                btn.add_css_class("active")
            else:
                btn.remove_css_class("active")

        def worker():
            run_out(["bash", f"{SCRIPTS_DIR}/power/power-{mode}.sh"], timeout=3.0)
            GLib.idle_add(self.refresh_active_tab)

        threading.Thread(target=worker, daemon=True).start()

    def _launch_and_close(self, cmd):
        spawn_detached(cmd)
        self.close_flyout()


class FlyoutApp(Gtk.Application):
    def __init__(self, initial_tab=None):
        super().__init__(application_id="org.ryan.WaybarFlyout")
        self.initial_tab = initial_tab
        self.telemetry = TelemetryReader()
        self.telemetry.sample_cpu_pct()
        self.win = None
        self.sock = None

    def do_startup(self):
        Gtk.Application.do_startup(self)
        provider = Gtk.CssProvider()
        provider.load_from_string(CSS)
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(),
            provider,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION,
        )
        self._setup_socket()
        self.hold()

    def do_activate(self):
        if self.initial_tab:
            tab = self.initial_tab
            self.initial_tab = None
            self.handle_command(f"open:{tab}")

    def _setup_socket(self):
        try:
            if os.path.exists(SOCK_PATH):
                os.unlink(SOCK_PATH)
        except OSError:
            pass
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.bind(SOCK_PATH)
        self.sock.listen(8)
        self.sock.setblocking(False)
        GLib.io_add_watch(self.sock.fileno(), GLib.IO_IN, self._on_sock_accept)

    def _on_sock_accept(self, _fd, _cond):
        try:
            conn, _ = self.sock.accept()
            data = conn.recv(256).decode("utf-8", errors="replace").strip()
            conn.close()
            if data:
                self.handle_command(data)
        except OSError:
            pass
        return True

    def handle_command(self, cmd: str):
        if cmd == "close":
            if self.win is not None:
                self.win.close_flyout()
            return
        if cmd == "quit":
            if self.win is not None:
                self.win.close_flyout()
            self.release()
            self.quit()
            return

        if ":" in cmd:
            action, tab = cmd.split(":", 1)
        else:
            action, tab = "toggle", cmd

        if action == "toggle":
            if self.win is not None and self.win.alive:
                if self.win.active_tab == tab:
                    self.win.close_flyout()
                else:
                    self.win.switch_tab(tab)
                    self.win.present()
            else:
                self.win = FlyoutWindow(self, tab)
                self.win.present()
        elif action == "open":
            if self.win is not None and self.win.alive:
                self.win.switch_tab(tab)
                self.win.present()
            else:
                self.win = FlyoutWindow(self, tab)
                self.win.present()


def main():
    initial_tab = None
    if len(sys.argv) >= 3 and sys.argv[1] == "--tab":
        initial_tab = sys.argv[2]
    app = FlyoutApp(initial_tab=initial_tab)
    app.run([])


if __name__ == "__main__":
    main()
