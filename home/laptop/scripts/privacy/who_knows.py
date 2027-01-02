#!/usr/bin/env python3
"""Who can see what this laptop does online: for the bar's privacy pill and the flyout's Privacy tab.

    who_knows.py waybar        the pill, as Waybar wants it
    who_knows.py json          everything the flyout shows
    who_knows.py plan WHAT...  for route.sh: what to switch for that, in order, or why it can't be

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
from dataclasses import asdict, dataclass, field, replace
from html import escape

RUNTIME = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
ADDRESS_CACHE = os.path.join(RUNTIME, "who-knows-address.json")
# Which company is behind a network. Learned while traffic goes out plainly, because from inside a
# tunnel there's no asking without a request that goes around it.
ISP_NAMES = os.path.expanduser("~/.local/state/who-knows/isps.json")

ALL, PART, NONE = 2, 1, 0

# The least that gets out, and where Tor may connect from. What each one does, and who sees to it:
# modules/laptop/networking/egress-lock.
LOCK_DIR = "/run/egress-lock"
LOCKS = {"off": "Off", "tls": "TLS", "tunnel": "Tunnel", "mullvad": "Mullvad", "tor": "Tor"}
# The highest lock each way out can meet. The rig meets Mullvad's if it sends things on that way. A
# tunnel that isn't here isn't in the kernel's rules either.
REACH = {"direct": "tls", "warp": "tunnel", "rig": "mullvad"}
TUNNELS = ("rig", "warp")


@dataclass
class Facts:
    route: str = "offline"  # direct, rig, warp, other, offline
    tor: bool = False  # on top of that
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
    browser: bool = False  # Tor Browser is open, and needs the daemon
    lock: str = "off"
    tor_lock: bool = False  # Tor only inside a tunnel


@dataclass
class Party:
    name: str
    you: int  # knows it's you: your address, or your account
    sites: int  # knows which sites you go to: src and dst on the screen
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
    short: str = ""  # for the pill, when nobody knows anything because nothing gets out


def gets_out(f: Facts) -> bool:
    """Whether the locks let anything through, the way things are switched."""
    if f.tor and f.tor_lock and f.route not in TUNNELS:
        return False
    order = list(LOCKS)
    return order.index("tor" if f.tor else REACH.get(f.route, "tls")) >= order.index(f.lock)


def describe(f: Facts) -> View:
    isp = f.isp or "ISP"
    home_isp = f.home_isp or "home ISP"
    upstream = f"{f.network} + upstream ISP" if f.network else "LAN + upstream ISP"
    address = " · ".join(x for x in (f.ip, f.place, f.org) if x)
    locked = f"Lock ≥ {LOCKS[f.lock]}"
    # Tor through the rig goes through Mullvad or is rejected there, locked or not.
    to_mullvad = f.route == "rig" and (f.mullvad or f.tor)

    if f.route == "offline":
        return View("No default route", "alarm", ["laptop"], [], "")
    if f.route == "rig" and not f.exit_online:
        return View("Exit node offline · no egress", "alarm", ["laptop", "rig"], [], "", short="exit offline")
    if not gets_out(f):
        why = "Tor lock · no tunnel under Tor" if f.tor else locked
        return View(f"{why} · egress rejected", "alarm", ["laptop"], [], "", short="blocked")
    if f.route == "rig" and (f.lock == "mullvad" or f.tor) and not f.ip:
        why = "Tor still connecting, or rig not exiting via Mullvad" if f.tor else "rig not exiting via Mullvad"
        return View(f"No answer · {why}", "alarm", ["laptop", "rig"], [], "", short="no answer")
    if f.route == "direct" and not f.tor and f.lock != "off" and f.dns == "plain":
        return View(f"{locked} · DHCP resolver rejected, no DNS", "alarm", ["laptop"], [], "", short="blocked")

    parties, path = [], ["laptop"]
    tunnel = "WireGuard → {}: volume, timing"
    # What the one that carries it can tell
    flows = "guard relay (so: Tor use), volume, timing" if f.tor else "SNI, dst IPs, volume, timing"
    sites = NONE if f.tor else ALL
    hidden = f.tor or to_mullvad
    level = "hidden"

    if f.route == "direct":
        path += [isp]
        level = "hidden" if f.tor else "seen"
        text = flows + (", DNS queries (cleartext)" if f.dns == "plain" else "")
        parties.append(Party(isp, ALL, sites, text, "ISP"))
        headline = "No tunnel" + (" · cleartext DNS" if f.dns == "plain" else "")

    elif f.route == "rig":
        path += ["rig"]
        if not f.at_home:
            parties.append(Party(upstream, ALL, NONE, tunnel.format("rig"), "Wi-Fi"))
        if to_mullvad:
            path += ["Mullvad"]
            parties.append(Party(home_isp, ALL, NONE, tunnel.format("Mullvad"), "ISP"))
            parties.append(Party("Mullvad", ALL, sites, f"Home WAN IP, {flows} · no-logs policy"))
            headline = "Exit node: rig → Mullvad"
        else:
            level = "seen"
            path += [home_isp]
            parties.append(Party(home_isp, ALL, ALL, flows, "ISP"))
            headline = "Exit node: rig · " + ("same WAN IP, no gain" if f.at_home else "home WAN IP")

    elif f.route == "warp":
        path += ["Cloudflare"]
        parties.append(Party(upstream, ALL, NONE, tunnel.format("Cloudflare"), "ISP"))
        if f.tor:
            # Both ends of it: who goes into Tor, and what's looked up when it comes out.
            text = f"WAN IP, {flows} · gets the DoH queries too, src: exit IP"
            parties.append(Party("Cloudflare WARP", ALL, PART, text, "Cloudflare"))
        else:
            text = "WAN IP, SNI, dst IPs, DNS queries"
            parties.append(Party("Cloudflare WARP + DoH", ALL, ALL, text, "Cloudflare"))
        headline = "WireGuard: Cloudflare WARP"

    else:
        path += [f.dev]
        parties.append(Party(upstream, ALL, NONE, f"Tunnel {f.dev}: volume, timing", "ISP"))
        parties.append(Party(f"{f.dev} operator", ALL, sites, flows, f.dev))
        headline = f"Default route: {f.dev} (unknown)"

    if f.tor:
        path += ["Tor"]
        under = {"direct": "no tunnel under it", "rig": "inside Mullvad", "warp": "inside WARP"}.get(f.route, f.dev)
        headline = f"Tor TransPort, {under} · TCP only"
        guard = "WAN IP" if f.route == "direct" else "tunnel's exit IP"
        text = f"Guard: {guard} · exit: SNI, dst IP · none has both"
        parties.append(Party("Tor relays", PART if f.route == "direct" else NONE, PART, text))

    # In WARP it's Cloudflare anyway, so that's one row above.
    if f.dns == "doh" and (f.tor or f.route != "warp"):
        parties.append(
            Party("Cloudflare DoH", NONE, ALL, "DNS queries · src: exit IP")
            if hidden
            else Party("Cloudflare DoH", ALL, ALL, "DNS queries · src: WAN IP", "Cloudflare")
        )
    elif f.dns == "plain" and f.route != "direct":
        parties.append(Party("DHCP resolver", ALL, ALL, "DNS queries (cleartext)", "DNS"))

    ours = "Exit IP" if hidden or f.route == "warp" else "WAN IP"
    seen_as = ", ".join(x for x in (f.ip, f.place) if x) or "pending"
    parties.append(
        Party("Destination servers", NONE if hidden else PART, PART, f"{ours} {seen_as} · cookies, fingerprint")
    )
    path += ["internet"]

    if f.tailscale:
        parties.append(Party("Tailscale", ALL, NONE, "Control plane: node keys, endpoints, presence"))

    if f.warp_up and f.route != "warp":
        level, headline = "alarm", "warp0 up · default route bypasses it"
    if f.dns == "dead":
        level, headline = "alarm", "DNS down · dnscrypt-proxy not running"
    elif f.dns == "plain":
        level = "alarm"
    if f.lock == "mullvad" and f.route == "rig" and not to_mullvad:
        level, headline = "alarm", f"{locked} · leaking: egress IP not Mullvad's"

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


def address(route_key, max_age, old_news=True):
    """What the internet sees, from the cache while the route is the same."""
    cached = load(ADDRESS_CACHE)
    if cached.get("key") == route_key and time.time() - cached.get("at", 0) < max_age:
        return cached["seen"]
    seen = run_json(["curl", "-s", "-m", "5", "https://am.i.mullvad.net/json"], 6)
    if not isinstance(seen, dict) or "ip" not in seen:
        # Old news about the same route beats nothing. About another route it would be a lie.
        return cached["seen"] if old_news and cached.get("key") == route_key else {}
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


class Refused(Exception):
    pass


def plan(f: Facts, *what) -> list:
    """What route.sh switches for `what`, in order. A lock or Tor brings along what it can't do
    without: it's the rig then. Anything else that a lock would leave without a way out is refused."""
    want, value = (*what, "")[:2]
    if want == "toggle-rig":
        want = "direct" if f.route == "rig" else "rig"
    steps, after, brings = [" ".join((want, *what[1:]))], f, False

    if want in ("direct", *TUNNELS) and not value:
        after = replace(f, route=want)
    elif want == "tor" and value in ("on", "off"):
        after, brings = replace(f, tor=value == "on"), value == "on"
        if value == "off" and not f.browser:
            steps.append("tor-daemon stop")
    elif want == "tor-daemon" and value == "start":
        # Only the daemon, for Tor Browser. The Tor lock holds it as if everything went through it.
        under = [] if f.route in TUNNELS or not f.tor_lock else ["rig"]
        return under + steps
    elif want == "tor-daemon" and value == "stop":
        return [] if f.tor or f.browser else steps
    elif want == "tor-lock" and value in ("on", "off"):
        after, brings = replace(f, tor_lock=value == "on"), True
    elif want == "lock" and value in LOCKS:
        after, brings = replace(f, lock=value), True
    elif want == "dns" and value in ("doh", "network"):
        if f.tor or f.route == "warp":
            raise Refused(f"{'Tor' if f.tor else 'WARP'} brings its own DNS")
        if value == "network" and f.lock != "off":
            raise Refused(f"Lock ≥ {LOCKS[f.lock]}: cleartext DNS is below it")
        return steps
    else:
        raise ValueError(what)

    # Locks first, so nothing gets out while the rest switches. Then a tunnel before the Tor inside it.
    if brings and value == "tor" and not after.tor:
        steps.append("tor on")
        after = replace(after, tor=True)
    if brings and not gets_out(after):
        steps.insert(-1 if steps[-1] == "tor on" else len(steps), "rig")
        after = replace(after, route="rig")
    if not gets_out(after):
        tor_lock = after.tor and after.tor_lock and after.route not in TUNNELS
        lock = "Tor lock" if tor_lock else f"Lock ≥ {LOCKS[f.lock]}"
        raise Refused(f"{lock}: {' '.join(what)} is below it")
    if f.dns == "plain" and not after.tor and (after.route != f.route or want == "direct" or after.lock != "off"):
        steps.append("dns doh")
    return steps


def refused(f: Facts, *what) -> str:
    try:
        plan(f, *what)
    except Refused as why:
        return str(why)
    return ""


def read_lock(name, default):
    try:
        with open(os.path.join(LOCK_DIR, name), encoding="utf-8") as file:
            return file.read().strip()
    except OSError:
        return default


def facts(max_age=1800, ask=True) -> Facts:
    """`ask`: also which address the internet sees, which can take seconds."""
    f = Facts(warp_up=os.path.isdir("/sys/class/net/warp0"))
    f.lock = read_lock("level", "off")
    f.tor_lock = read_lock("tor", "any") == "tunneled"

    way = run_json(["ip", "-j", "route", "get", "1.1.1.1"]) or [{}]
    lines = run_json(["ip", "-j", "route", "show", "default"]) or [{}]
    f.dev = way[0].get("dev", "")
    line = lines[0].get("dev", "")

    units = run(
        ["systemctl", "is-active", "tor.service", "dnscrypt-proxy-tor.service", "dnscrypt-proxy-direct.service"]
    ).splitlines()
    tor, tor_dns, doh = [u == "active" for u in (units + ["", "", ""])[:3]]
    f.dns = dns_state(tor_dns or doh)
    f.tor = tor and tor_dns
    f.browser = bool(run(["pgrep", "-u", str(os.getuid()), "-f", "^/nix/store/[^ ]*/tor-browser/firefox"]))

    status = run_json(["tailscale", "status", "--json"]) or {}
    f.tailscale = status.get("BackendState") == "Running"
    exit_node = status.get("ExitNodeStatus") or {}

    network = (run(["nmcli", "-g", "GENERAL.TYPE,GENERAL.CONNECTION,GENERAL.CON-UUID", "dev", "show", line]) if line else "").splitlines()
    kind, name, uuid = (network + ["", "", ""])[:3]
    f.network = name if kind == "wifi" else ""

    if not f.dev or not line:
        f.route = "offline"
        return f
    if f.dev == "tailscale0":
        f.route = "rig"
        f.exit_online = bool(exit_node.get("Online"))
        rig = next((p for p in (status.get("Peer") or {}).values() if p.get("ExitNode")), {})
        f.at_home = is_home(rig)
    elif f.dev == line:
        f.route = "direct"
    else:
        f.route = "warp" if f.dev == "warp0" else "other"

    if not ask or (f.route == "rig" and not f.exit_online) or not gets_out(f):
        return f
    # Where the rig rejects what can't go through Mullvad, no answer can mean just that: then the last
    # one isn't true any more.
    strict = f.route == "rig" and (f.tor or f.lock == "mullvad")
    way = f"{f.route} {f.tor} {f.dev} {uuid} {exit_node.get('ID', '')}"
    seen = address(way, min(max_age, 60) if strict else max_age, not strict)
    f.ip = seen.get("ip", "")
    f.place = ", ".join(x for x in (seen.get("city"), seen.get("country")) if x)
    f.org = short_org(seen.get("organization"))
    f.mullvad = bool(seen.get("mullvad_exit_ip"))

    isps = load(ISP_NAMES)
    key = {"direct": uuid, "rig": "home"}.get(f.route)
    if key and f.org and not f.mullvad and not f.tor and isps.get(key) != f.org:
        isps[key] = f.org
        save(ISP_NAMES, isps)
    f.isp, f.home_isp = isps.get(uuid, ""), isps.get("home", "")
    return f


# What the rig itself shows the world. Its kernel says which way each user's traffic goes, so this
# stays right whether all of it goes through a VPN or only the torrents.
RIG_SCRIPT = """
way() {
    dev=$(ip -o route get 1.1.1.1 "$@" | sed -n 's/.* dev \\([^ ]*\\).*/\\1/p')
    if ip -d -o link show dev "$dev" | grep -q wireguard; then echo vpn; else echo plain; fi
}
way uid "$(id -u)"
way mark 0x80000  # tailscaled, which looks up the names
way uid "$(id -u media)"
systemctl is-active qbittorrent.service
systemctl is-active firewall.service  # lets media into the tunnel only (rig.vpn.only)
"""


def rig_lines(out: str):
    """[(what, who sees it, level)] from the script's five lines."""
    got = out.split()
    if len(got) != 5:
        return [("ssh rig", "No answer", "unknown")]
    web, names, torrents, client, firewall = got
    if client != "active":
        swarm = ("qbittorrent.service inactive", "hidden")
    elif torrents == "vpn":
        swarm = ("WireGuard · exit IP in swarm", "hidden")
    elif firewall == "active":
        swarm = ("No tunnel · egress rejected by netfilter", "hidden")
    else:
        swarm = ("No tunnel · BitTorrent visible to ISP, WAN IP in swarm", "alarm")
    return [
        ("Default", *(("WireGuard", "hidden") if web == "vpn" else ("No tunnel · SNI, dst IPs visible to ISP", "seen"))),
        ("DNS", *(("Cloudflare DoH · src: exit IP", "hidden") if names == "vpn" else ("Cloudflare DoH · src: WAN IP", "seen"))),
        ("Torrents", *swarm),
    ]


def rig():
    return rig_lines(run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=4", "rig", "bash -s"], 7, RIG_SCRIPT))


# ---------------------------------------------------------------- the pill

ICONS = {"direct": "󰖩", "rig": "󰈆", "warp": "󰅠", "other": "󰖂", "offline": "󰤭"}
DOTS = {ALL: "●", PART: "◐", NONE: "○"}


def pill(f: Facts, v: View):
    icon = ICONS[f.route] + (" 󰒃" if f.tor else "")
    if f.lock != "off" or (f.tor and f.tor_lock):
        icon += " 󰌾"
    if f.route == "offline":
        text = icon
    elif not v.parties:
        text = f"{icon}  {v.short}"
    else:
        text = f"{icon}   󰈈  {', '.join(v.watchers)}" if v.watchers else f"{icon}   󰈉  none"

    rows = [f"<b>{escape(v.headline)}</b>", f"<span foreground='#939293'>{escape(' → '.join(v.path))}</span>"]
    if v.parties:
        width = max(len(p.name) for p in v.parties)
        rows += ["", f"<span foreground='#727072'>{'':<{width}}  src  dst</span>"]
        for p in v.parties:
            color = "#ff6188" if p.watches else "#e2e1de"
            rows.append(
                f"<span foreground='{color}'>{escape(p.name.ljust(width))}   {DOTS[p.you]}    {DOTS[p.sites]}</span>"
            )
    if f.lock != "off":
        rows += ["", f"Lock ≥ {LOCKS[f.lock]}: anything weaker is rejected"]
    if f.tor_lock:
        rows += ["", "Tor lock: only inside WARP or Mullvad"]
    rows += ["", "<span foreground='#727072'>Click: details  ·  Right-click: toggle exit node</span>"]
    return {"text": text, "class": v.level, "tooltip": "\n".join(rows)}


def main():
    what, *rest = sys.argv[1:] or [""]
    if what == "plan" and rest:
        try:
            print("\n".join(plan(facts(ask=False), *rest)))
        except Refused as why:
            sys.exit(str(why))
        except ValueError:
            sys.exit(2)
        return
    if what not in ("waybar", "json") or rest:
        sys.exit(__doc__)
    f = facts()
    v = describe(f)
    print(json.dumps(pill(f, v) if what == "waybar" else {"facts": asdict(f), "view": asdict(v)}, ensure_ascii=False))


if __name__ == "__main__":
    main()
