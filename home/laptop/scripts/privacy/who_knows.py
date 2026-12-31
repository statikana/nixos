#!/usr/bin/env python3
"""Who can see what this laptop does online: for the bar's privacy pill and the flyout's Privacy tab.

    who_knows.py waybar    the pill, as Waybar wants it
    who_knows.py json      everything the flyout shows

It never believes a mode's name. `facts()` asks the kernel which way traffic really goes, Tailscale
whether the exit node answers, and a server on the internet which address it sees. `describe()`
turns that into who knows what, and touches nothing, so test_who_knows.py can try every case.

The address comes from am.i.mullvad.net: it's the one that can say "this is one of ours", which the
laptop can't know when the rig is the one behind Mullvad. So Mullvad sees this check, from whatever
address the sites see too. It's asked when the route changes, and when the last answer is old.
"""

import ipaddress
import json
import os
import re
import subprocess
import sys
import time
from dataclasses import asdict, dataclass, field
from html import escape

RUNTIME = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
ADDRESS_CACHE = os.path.join(RUNTIME, "who-knows-address.json")
# Which company is behind a network. Learned while traffic goes out plainly, because from inside a
# tunnel there's no asking without a request that goes around it.
ISP_NAMES = os.path.expanduser("~/.local/state/who-knows/isps.json")

ALL, PART, NONE = 2, 1, 0


@dataclass
class Facts:
    route: str = "offline"  # direct, rig, warp, mullvad, tor, other, offline
    dev: str = ""
    network: str = ""  # the Wi-Fi's name, or "" on a cable
    dns: str = "doh"  # doh, plain, dead
    exit_online: bool = True
    at_home: bool = True  # only means something when the route is the rig
    tailscale: bool = True
    warp_up: bool = False
    isp: str = ""  # behind the network the laptop is on
    home_isp: str = ""  # behind the rig
    ip: str = ""
    place: str = ""
    org: str = ""
    mullvad: bool = False
    can_mullvad: bool = False  # whether the laptop has a Mullvad mode of its own


@dataclass
class Party:
    name: str
    you: int  # knows it's you: your address, or your account
    sites: int  # knows which sites you go to
    text: str
    short: str = ""

    @property
    def watches(self):
        return self.you == ALL and self.sites == ALL


@dataclass
class View:
    headline: str
    level: str  # hidden: no ISP sees the sites. seen: one does. alarm: something isn't right
    path: list
    parties: list
    address: str
    watchers: list = field(default_factory=list)


def describe(f: Facts) -> View:
    isp = f.isp or "your ISP"
    home_isp = f.home_isp or "your ISP at home"
    where = f"{f.network} and its ISP" if f.network else "This network's ISP"
    address = " · ".join(x for x in (f.ip, f.place, f.org) if x)

    if f.route == "offline":
        return View("Not connected, so nobody sees anything.", "alarm", ["laptop"], [], "")
    if f.route == "rig" and not f.exit_online:
        return View(
            "The rig is off, so nothing gets out. Pick another way.", "alarm", ["laptop", "rig"], [], ""
        )

    parties, path = [], ["laptop"]
    tunnel = "Only a locked tunnel to {}: how much, and when."
    names = "Which sites, and when. Not what you do there."
    hidden = f.route in ("tor", "mullvad") or (f.route == "rig" and f.mullvad)
    level = "hidden"

    if f.route == "direct":
        level = "seen"
        path += [isp]
        text = names + (" Every lookup too, it's not encrypted." if f.dns == "plain" else "")
        parties.append(Party(isp[:1].upper() + isp[1:], ALL, ALL, text, "ISP"))
        headline = f"{isp[:1].upper() + isp[1:]} sees which sites you visit."

    elif f.route == "rig":
        path += ["rig"]
        if not f.at_home:
            parties.append(Party(where, ALL, NONE, tunnel.format("your home"), "Wi-Fi"))
        name = home_isp[:1].upper() + home_isp[1:]
        if f.mullvad:
            path += ["Mullvad"]
            parties.append(Party(name, ALL, NONE, tunnel.format("Mullvad"), "ISP"))
            parties.append(
                Party("Mullvad", ALL, ALL, "Your home address and which sites. It says it keeps neither.")
            )
            headline = "No ISP sees your sites. Mullvad could."
        else:
            level = "seen"
            path += [home_isp]
            parties.append(Party(name, ALL, ALL, names, "ISP"))
            headline = (
                "The rig hides nothing here: it's on the same line as you."
                if f.at_home
                else f"This Wi-Fi sees nothing. {name} still does, at home."
            )

    elif f.route == "warp":
        path += ["Cloudflare"]
        parties.append(Party(where, ALL, NONE, tunnel.format("Cloudflare"), "ISP"))
        parties.append(
            Party("Cloudflare", ALL, ALL, "What an ISP sees: your address and which sites. Every lookup too.")
        )
        headline = "Your ISP sees nothing. Cloudflare sees it instead."

    elif f.route == "mullvad":
        path += ["Mullvad"]
        parties.append(Party(where, ALL, NONE, tunnel.format("Mullvad"), "ISP"))
        parties.append(Party("Mullvad", ALL, ALL, "Your address and which sites. It says it keeps neither."))
        headline = "Your ISP sees nothing. Mullvad could."
        if f.ip and not f.mullvad:
            level = "alarm"
            headline = "Mullvad is on, but traffic comes out somewhere else."

    elif f.route == "tor":
        path += ["Tor"]
        parties.append(Party(where, ALL, NONE, "That you use Tor: how much, and when.", "ISP"))
        parties.append(
            Party("Tor's volunteers", PART, PART, "The first one knows you, the last one the site. None knows both.")
        )
        headline = "Nobody sees both you and your sites."

    else:
        path += [f.dev]
        parties.append(Party(where, ALL, NONE, tunnel.format(f.dev), "ISP"))
        parties.append(Party(f"Whoever runs {f.dev}", ALL, ALL, names, f.dev))
        headline = f"Everything goes through {f.dev}, which this panel doesn't know."

    # Lookups. In WARP it's Cloudflare anyway, so that's one line above.
    if f.dns == "doh" and f.route != "warp":
        parties.append(
            Party("Cloudflare, for DNS", NONE, ALL, "Every name that's looked up, but not by whom.")
            if hidden
            else Party(
                "Cloudflare, for DNS", ALL, ALL, "Every name you look up, and your address.", "Cloudflare"
            )
        )
    elif f.dns == "plain" and f.route != "direct":
        parties.append(
            Party("This network's DNS", ALL, ALL, "Every name you look up, if it answers at all.", "DNS")
        )

    seen_as = f"{f.ip}, {f.place}" if f.ip and f.place else (f.ip or "an address")
    if hidden:
        site = Party("The sites", NONE, PART, f"{seen_as}, shared with others. And you, if you sign in.")
    elif f.route == "warp":
        site = Party("The sites", PART, PART, f"{seen_as}: Cloudflare's, not yours. And you, if you sign in.")
    else:
        site = Party("The sites", PART, PART, f"Your address: {seen_as}. And you, if you sign in.")
    parties.append(site)
    path += ["sites"]

    if f.tailscale:
        parties.append(
            Party("Tailscale", ALL, NONE, "Which devices you have, their addresses, and when they're on.")
        )

    if f.warp_up and f.route != "warp":
        level, headline = "alarm", "WARP is on, but traffic goes around it."
    if f.dns == "dead":
        level, headline = "alarm", "Lookups go nowhere: the DNS program on this laptop isn't running."
    elif f.dns == "plain":
        level = "alarm"

    watchers = list(dict.fromkeys(p.short or p.name for p in parties if p.watches))
    return View(headline, level, path, parties, address, watchers)


# ---------------------------------------------------------------- asking the system


def run(cmd, timeout=3.0, stdin=None):
    try:
        done = subprocess.run(
            cmd,
            input=stdin,
            stdin=None if stdin is not None else subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=timeout,
        )
        return done.stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


def run_json(cmd, timeout=3.0):
    try:
        return json.loads(run(cmd, timeout) or "null")
    except ValueError:
        return None


def load(path):
    try:
        with open(path, encoding="utf-8") as file:
            return json.load(file)
    except (OSError, ValueError):
        return {}


def save(path, data):
    """Whole or not at all: the bar and the flyout both write it."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    part = f"{path}.{os.getpid()}.{time.monotonic_ns()}"
    with open(part, "w", encoding="utf-8") as file:
        json.dump(data, file)
    os.replace(part, path)


def short_org(name):
    return re.sub(r",?\s+(LLC|L\.L\.C\.|Inc\.?|Ltd\.?|Corp\.?|Corporation|GmbH|AB|B\.V\.)$", "", name or "").strip()


def address(route_key, max_age):
    """What the internet sees, from the cache while the route is the same."""
    cached = load(ADDRESS_CACHE)
    if cached.get("key") == route_key and time.time() - cached.get("at", 0) < max_age:
        return cached["seen"]
    seen = run_json(["curl", "-s", "-m", "5", "https://am.i.mullvad.net/json"], 6)
    if not isinstance(seen, dict) or "ip" not in seen:
        # Old news about the same route beats nothing. About another route it would be a lie.
        return cached["seen"] if cached.get("key") == route_key else {}
    save(ADDRESS_CACHE, {"key": route_key, "at": time.time(), "seen": seen})
    return seen


def dns_state(doh_running):
    try:
        with open("/etc/resolv.conf", encoding="utf-8") as file:
            servers = re.findall(r"^nameserver\s+(\S+)", file.read(), re.M)
    except OSError:
        servers = []
    if servers and all(s in ("127.0.0.1", "::1") for s in servers):
        return "doh" if doh_running else "dead"
    return "plain"


def is_home(rig):
    """The rig answers from an address on this same network. No address while it's in use means a
    relay, so somewhere else. Not known yet counts as home: sooner too little hidden than too much."""
    addr = (rig.get("CurAddr") or "").rsplit(":", 1)[0].strip("[]")
    if not addr:
        return not rig.get("Active")
    return ipaddress.ip_address(addr).is_private


def facts(max_age=1800) -> Facts:
    f = Facts(warp_up=os.path.isdir("/sys/class/net/warp0"))
    f.can_mullvad = os.path.exists("/etc/systemd/system/dns-proxy-mullvad.service")

    way = run_json(["ip", "-j", "route", "get", "1.1.1.1"]) or [{}]
    lines = run_json(["ip", "-j", "route", "show", "default"]) or [{}]
    f.dev = way[0].get("dev", "")
    line = lines[0].get("dev", "")

    units = run(
        ["systemctl", "is-active", "tor.service", "dnscrypt-proxy-tor.service", "dnscrypt-proxy-direct.service"]
    ).splitlines()
    tor, tor_dns, doh = [u == "active" for u in (units + ["", "", ""])[:3]]
    f.dns = dns_state(tor_dns or doh)

    status = run_json(["tailscale", "status", "--json"]) or {}
    f.tailscale = status.get("BackendState") == "Running"
    exit_node = status.get("ExitNodeStatus") or {}

    network = (run(["nmcli", "-g", "GENERAL.TYPE,GENERAL.CONNECTION,GENERAL.CON-UUID", "dev", "show", line]) if line else "").splitlines()
    kind, name, uuid = (network + ["", "", ""])[:3]
    f.network = name if kind == "wifi" else ""

    if not f.dev or not line:
        f.route = "offline"
        return f
    if tor and tor_dns:
        f.route = "tor"
    elif f.dev == "tailscale0":
        f.route = "rig"
        f.exit_online = bool(exit_node.get("Online"))
        rig = next((p for p in (status.get("Peer") or {}).values() if p.get("ExitNode")), {})
        f.at_home = is_home(rig)
    elif f.dev == line:
        f.route = "direct"
    else:
        f.route = {"warp0": "warp", "mullvad0": "mullvad"}.get(f.dev, "other")

    if f.route == "rig" and not f.exit_online:
        return f
    seen = address(f"{f.route} {f.dev} {uuid} {exit_node.get('ID', '')}", max_age)
    f.ip = seen.get("ip", "")
    f.place = ", ".join(x for x in (seen.get("city"), seen.get("country")) if x)
    f.org = short_org(seen.get("organization"))
    f.mullvad = bool(seen.get("mullvad_exit_ip"))

    isps = load(ISP_NAMES)
    key = {"direct": uuid, "rig": "home"}.get(f.route)
    if key and f.org and not f.mullvad and isps.get(key) != f.org:
        isps[key] = f.org
        save(ISP_NAMES, isps)
    f.isp, f.home_isp = isps.get(uuid, ""), isps.get("home", "")
    return f


# What the rig itself shows the world. Its kernel says which way each user's traffic goes, so this
# stays right whether all of it goes through a VPN or only the torrents.
RIG_SCRIPT = """
way() {
    dev=$(ip -o route get 1.1.1.1 uid "$1" | sed -n 's/.* dev \\([^ ]*\\).*/\\1/p')
    if ip -d -o link show dev "$dev" | grep -q wireguard; then echo vpn; else echo plain; fi
}
way "$(id -u)"
way "$(id -u media)"
systemctl is-active qbittorrent.service
"""


def rig_lines(out: str):
    """[(what, who sees it, level)] from the script's three lines."""
    got = out.split()
    if len(got) != 3:
        return [("The rig", "Can't be asked right now.", "unknown")]
    web, torrents, client = got
    return [
        (
            "Web",
            "The ISP sees only a tunnel." if web == "vpn" else "The ISP sees which sites.",
            "hidden" if web == "vpn" else "seen",
        ),
        (
            "Torrents",
            "Off."
            if client != "active"
            else "The ISP sees only a tunnel, and peers see the VPN's address."
            if torrents == "vpn"
            else "The ISP sees that it's torrents, and peers see your home address.",
            "hidden" if torrents == "vpn" or client != "active" else "alarm",
        ),
    ]


def rig():
    return rig_lines(run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=4", "rig", "bash -s"], 7, RIG_SCRIPT))


# ---------------------------------------------------------------- the pill

ICONS = {"direct": "󰖩", "rig": "󰒋", "warp": "󰅠", "mullvad": "󰦝", "tor": "󰒃", "other": "󰖂", "offline": "󰤭"}
DOTS = {ALL: "●", PART: "◐", NONE: "○"}


def pill(f: Facts, v: View):
    icon = ICONS[f.route]
    if f.route == "offline":
        text = icon
    elif not v.parties:
        text = f"{icon} rig is off"
    else:
        text = f"{icon}   󰈈  {', '.join(v.watchers)}" if v.watchers else f"{icon}   󰈉  nobody"

    rows = [f"<b>{escape(v.headline)}</b>", f"<span foreground='#939293'>{escape(' → '.join(v.path))}</span>"]
    if v.parties:
        width = max(len(p.name) for p in v.parties)
        rows += ["", f"<span foreground='#727072'>{'':<{width}}  you  sites</span>"]
        for p in v.parties:
            color = "#ff6188" if p.watches else "#e2e1de"
            rows.append(
                f"<span foreground='{color}'>{escape(p.name):<{width}}   {DOTS[p.you]}     {DOTS[p.sites]}</span>"
            )
    rows += ["", "<span foreground='#727072'>Click: details  ·  Right-click: through the rig, or not</span>"]
    return {"text": text, "class": v.level, "tooltip": "\n".join(rows)}


def main():
    what = sys.argv[1] if len(sys.argv) == 2 else ""
    if what not in ("waybar", "json"):
        sys.exit(__doc__)
    f = facts()
    v = describe(f)
    print(json.dumps(pill(f, v) if what == "waybar" else {"facts": asdict(f), "view": asdict(v)}, ensure_ascii=False))


if __name__ == "__main__":
    main()
