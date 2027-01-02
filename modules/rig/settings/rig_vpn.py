"""The rig's way out through Mullvad, so the ISP sees one tunnel and nothing of what's in it.

    rig-vpn                    how it stands
    rig-vpn login              asks for the account number, once, and makes this machine a device of it
    rig-vpn mode all           everything, but for who's in `rig.vpn.direct` (vpn.nix)
    rig-vpn mode torrents      only the torrent client and what's around it
    rig-vpn mode off           nothing, and who's in `rig.vpn.only` has no internet (vpn.nix)
    rig-vpn city [us-chi]      where it comes out. Without a name: what there is
    rig-vpn exit-node on|off   whether what phones and laptops send through the rig goes in too
    rig-vpn logout             forget the key. Take the device off the account at mullvad.net/account/devices

It's plain WireGuard in the kernel, and which traffic goes in is up to routing rules:

    5200-5209  what goes in although it's Tailscale's: the names it looks up for everybody here
    5300-5339  who goes around it: exit-node traffic if that's off, then rig.vpn.direct
    5340       what's near (the home network) stays near
    5341-5359  who goes in: everybody, or the torrent users, and exit-node traffic if that's on
    table 5151 the tunnel, and under it mullvad-dead, which refuses everything (vpn.nix)

That last one is the kill switch. When the tunnel is gone the rules are still there, and lead nowhere.
It's an interface and not an `unreachable` route, because then there'd be no way back to anywhere
either, and Linux takes the answers to what goes around the VPN for spoofed: the site would go down too.
The rules are in place before the network is (rig-vpn.service), and a change adds before it takes away,
so there's no moment without them. Tailscale's own rules (5210-5270) come before the rest: it stays outside.

`rig-vpn watch` runs every minute, and moves to another server in the same city when one stops answering.
"""

from __future__ import annotations

import argparse
import getpass
import json
import os
import pwd
import random
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

STATE = Path("/var/lib/rig-vpn")
DEVICE, SETTINGS, RELAYS = STATE / "device.json", STATE / "settings.json", STATE / "relays.json"
CONFIG = json.loads(Path(os.environ["RIG_VPN_CONFIG"]).read_text()) if "RIG_VPN_CONFIG" in os.environ else {"direct": [], "torrents": [], "only": [], "resolvers": []}
API = os.environ.get("RIG_VPN_API", "https://api.mullvad.net")
SEES = os.environ.get("RIG_VPN_SEES", "https://am.i.mullvad.net/json")
LINK, DEAD, TABLE, MARK, PORT = "mullvad0", "mullvad-dead", 5151, 0xCA6C, 51820
TAILSCALE = {"fwmark": 0x80000, "fwmask": 0xFF0000}  # what tailscaled sends itself
MODES = ("off", "torrents", "all")
DEFAULTS = {"mode": "off", "city": "us-chi", "exit_node": True, "server": ""}
STALE_S = 200  # WireGuard shakes hands every two minutes while anything goes through


def read(path: Path) -> dict:
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return {}


def write(path: Path, data: object) -> None:
    STATE.mkdir(mode=0o700, exist_ok=True)
    part = path.with_suffix(".part")
    part.touch(mode=0o600)
    part.write_text(json.dumps(data, indent=1))
    part.replace(path)


def settings() -> dict:
    return DEFAULTS | read(SETTINGS)


def sh(*cmd: str, stdin: str | None = None, check: bool = True) -> str:
    done = subprocess.run(cmd, input=stdin, capture_output=True, text=True, check=False)
    if check and done.returncode:
        raise SystemExit(f"rig-vpn: {' '.join(cmd[:4])}: {done.stderr.strip()}")
    return done.stdout.strip()


# ---- Mullvad ----


def api(path: str, body: dict | None = None, token: str = "") -> object:
    headers = {"Content-Type": "application/json"} | ({"Authorization": f"Bearer {token}"} if token else {})
    ask = urllib.request.Request(API + path, json.dumps(body).encode() if body else None, headers)
    try:
        with urllib.request.urlopen(ask, timeout=20) as answer:
            return json.load(answer)
    except urllib.error.HTTPError as e:
        try:
            said = json.load(e)
        except ValueError:
            said = {}
        why = said.get("error") or said.get("detail") or f"HTTP {e.code} {json.dumps(said)}"
        if said.get("code") == "MAX_DEVICES_REACHED":
            why = "the account has 5 devices already. Take one off at https://mullvad.net/account/devices"
        raise SystemExit(f"rig-vpn: Mullvad says: {why}") from None
    except OSError as e:
        raise SystemExit(f"rig-vpn: can't reach Mullvad: {e}") from None


def fetch_relays() -> list[dict]:
    got = [
        {
            "host": r["hostname"],
            "city": f"{r['country_code']}-{r['city_code']}",
            "place": f"{r['city_name'].split(',')[0]}, {r['country_name'] if r['country_code'] != 'us' else 'USA'}",
            "ip": r["ipv4_addr_in"],
            "key": r["pubkey"],
        }
        for r in api("/www/relays/wireguard/")
        if r["active"]
    ]
    if got:
        write(RELAYS, got)
    return got


def relays() -> list[dict]:
    return read(RELAYS) or fetch_relays()


def pick(servers: list[dict], city: str, but: str = "") -> dict:
    there = [r for r in servers if r["city"] == city]
    if not there:
        raise SystemExit(f"rig-vpn: no server in {city!r}. `rig-vpn city` lists them")
    return random.choice([r for r in there if r["host"] != but] or there)


# ---- routing ----


def rules(mode: str, exit_node: bool, direct: list[int], torrents: list[int], resolvers: list[str]) -> list[dict]:
    """The rules a mode needs, in the words of `ip -j rule`."""
    near = {"priority": 5340, "table": "main", "suppress_prefixlen": 0}
    tunnel = str(TABLE)
    names = [{"priority": 5200 + i, "dst": ip, **TAILSCALE, "table": tunnel} for i, ip in enumerate(resolvers)]
    if mode == "all":
        around = [] if exit_node else [{"priority": 5300, "iif": "tailscale0", "table": "main"}]
        around += [{"priority": 5301 + i, "uid_start": u, "uid_end": u, "table": "main"} for i, u in enumerate(direct)]
        return [*names, *around, near, {"priority": 5350, "not": True, "fwmark": MARK, "table": tunnel}]
    if mode == "torrents":
        inside = [{"priority": 5341 + i, "uid_start": u, "uid_end": u, "table": tunnel} for i, u in enumerate(torrents)]
        # What's forwarded has no user here. Its names go along: tailscaled looks them up for phones.
        through = [{"priority": 5359, "iif": "tailscale0", "table": tunnel}]
        return [*names, near, *inside, *through] if exit_node else [near, *inside]
    return []


def as_known(rule: dict) -> tuple:
    mark, mask = (int(v, 16) if isinstance(v, str) else v for v in (rule.get("fwmark"), rule.get("fwmask")))
    return (
        rule["priority"],
        rule.get("iif", ""),
        rule.get("dst", ""),
        rule.get("uid_start", -1),
        "not" in rule,
        mark,
        mask,
        rule["table"],
        rule.get("suppress_prefixlen", -1),
    )


def as_args(rule: dict) -> list[str]:
    args = ["not"] if "not" in rule else []
    if "dst" in rule:
        args += ["to", rule["dst"]]
    if "iif" in rule:
        args += ["iif", rule["iif"]]
    if "uid_start" in rule:
        args += ["uidrange", f"{rule['uid_start']}-{rule['uid_end']}"]
    if "fwmark" in rule:
        args += ["fwmark", str(rule["fwmark"]) + (f"/{rule['fwmask']}" if "fwmask" in rule else "")]
    args += ["lookup", str(rule["table"])]
    if "suppress_prefixlen" in rule:
        args += ["suppress_prefixlength", str(rule["suppress_prefixlen"])]
    return [*args, "priority", str(rule["priority"])]


def set_rules(want: list[dict]) -> None:
    for family in ("-4", "-6"):
        have = [r for r in json.loads(sh("ip", family, "-j", "rule") or "[]") if 5200 <= r["priority"] < 5210 or 5300 <= r["priority"] < 5400]
        known = {as_known(r) for r in have}
        for rule in want:
            if family == "-6" and "dst" in rule:
                continue
            if as_known(rule) not in known:
                sh("ip", family, "rule", "add", *as_args(rule))
        wanted = {as_known(r) for r in want}
        for rule in have:
            if as_known(rule) not in wanted:
                sh("ip", family, "rule", "del", *as_args(rule), check=False)


def uids(names: list[str]) -> list[int]:
    return [pwd.getpwnam(n).pw_uid for n in names]


def connect(server: dict) -> None:
    """Points the tunnel at this server. The rules don't notice."""
    device = read(DEVICE)
    if not Path(f"/sys/class/net/{LINK}").exists():
        sh("ip", "link", "add", LINK, "type", "wireguard")
    sh("wg", "set", LINK, "private-key", "/dev/stdin", "fwmark", str(MARK), stdin=device["private"])
    for key in sh("wg", "show", LINK, "peers").split():
        sh("wg", "set", LINK, "peer", key, "remove")
    # IPv6 goes in the tunnel's table to end there: the house has none, so nothing misses it.
    sh("wg", "set", LINK, "peer", server["key"], "endpoint", f"{server['ip']}:{PORT}", "allowed-ips", "0.0.0.0/0", "persistent-keepalive", "25")
    sh("ip", "address", "replace", device["address"], "dev", LINK)
    sh("ip", "link", "set", LINK, "mtu", "1380", "up")
    sh("ip", "route", "replace", "default", "dev", LINK, "table", str(TABLE), "metric", "10")


def apply(now: dict) -> None:
    mode = now["mode"]
    want = rules(mode, now["exit_node"], uids(CONFIG["direct"]), uids(CONFIG["torrents"]), CONFIG["resolvers"])
    if mode == "off":
        # The tunnel first: what still has its address can't go out another way once that's gone.
        sh("ip", "link", "del", LINK, check=False)
        set_rules(want)
        sh("ip", "link", "del", DEAD, check=False)
        return
    if not Path(f"/sys/class/net/{DEAD}").exists():
        sh("ip", "link", "add", DEAD, "type", "dummy")
    sh("ip", "link", "set", DEAD, "up")
    sh("ip", "route", "replace", "default", "dev", DEAD, "table", str(TABLE), "metric", "4000")
    for family in ("-4", "-6"):
        sh("ip", family, "route", "replace", "unreachable", "default", "table", str(TABLE), "metric", "5000")
    set_rules(want)  # before the tunnel: until that's there they lead nowhere, which is right
    servers = relays()
    server = next((r for r in servers if r["host"] == now["server"] and r["city"] == now["city"]), None)
    connect(server or pick(servers, now["city"]))
    write(SETTINGS, now | {"server": (server or current(servers) or {}).get("host", "")})


def current(servers: list[dict]) -> dict | None:
    peers = sh("wg", "show", LINK, "peers", check=False).split()
    return next((r for r in servers if peers and r["key"] == peers[0]), None)


def handshake_age() -> int | None:
    """Seconds since the server last answered, or None if it never did."""
    out = sh("wg", "show", LINK, "latest-handshakes", check=False).split()
    return int(time.time()) - int(out[1]) if len(out) == 2 and out[1] != "0" else None


def answers(seconds: int = 12) -> bool:
    for _ in range(seconds * 2):
        if handshake_age() is not None:
            return True
        time.sleep(0.5)
    return False


def seen_as(user: str = "") -> dict:
    who = ["runuser", "-u", user, "--"] if user else []
    try:
        return json.loads(sh(*who, "curl", "-s", "-m", "10", SEES, check=False) or "{}")
    except ValueError:
        return {}


# ---- commands ----


def change(**new) -> None:
    """Puts a setting in place, and the one before back if the tunnel doesn't come up with it."""
    if new.get("mode") != "off" and not DEVICE.exists():
        raise SystemExit("rig-vpn: not signed in yet. From the laptop: ssh -t root@rig rig-vpn login")
    before = settings()
    now = before | new
    if now["mode"] != "off":
        pick(relays(), now["city"])
    write(SETTINGS, now)
    apply(now)
    if now["mode"] == "off":
        print("off: everything goes out through the ISP" + (f", but for {', '.join(CONFIG['only'])}: no internet until it's on again" if CONFIG["only"] else ""))
        return
    inside = CONFIG["torrents"][0] if now["mode"] == "torrents" else ""
    up = answers()
    seen = seen_as(inside) if up else {}
    if not seen.get("mullvad_exit_ip"):
        why = f"the server answers, but nothing gets through the tunnel (seen as {seen.get('ip', 'nobody')})" if up else "no answer from the server"
        write(SETTINGS, before)
        apply(before)
        raise SystemExit(f"rig-vpn: {why}, so it's back to {before['mode']} in {before['city']}")
    print(f"{now['mode']}: out through {settings()['server']} as {seen.get('ip')}")


def login() -> None:
    print("The account number is on https://mullvad.net/account. It's used once, and not kept.")
    number = "".join(getpass.getpass("Account number: ").split())
    if not (number.isdigit() and len(number) == 16):
        raise SystemExit("rig-vpn: an account number is 16 digits")
    token = api("/auth/v1/token", {"account_number": number})["access_token"]
    private = sh("wg", "genkey")
    public = sh("wg", "pubkey", stdin=private)
    got = api("/accounts/v1/devices", {"pubkey": public, "hijack_dns": False}, token)
    write(DEVICE, {"private": private, "address": got["ipv4_address"], "name": got.get("name", "")})
    fetch_relays()
    print(f"signed in: this machine is {got.get('name', 'a device')!r} there. Now: rig-vpn mode all, or the Rig tab in the bar")


def logout() -> None:
    if settings()["mode"] != "off":
        change(mode="off")
    DEVICE.unlink(missing_ok=True)


def watch() -> None:
    now = settings()
    if now["mode"] == "off" or not DEVICE.exists():
        return
    age = handshake_age()
    if age is not None and age < STALE_S:
        if time.time() - RELAYS.stat().st_mtime > 7 * 86400:
            fetch_relays()
        return
    for _ in range(3):
        server = pick(relays(), now["city"], but=settings()["server"])
        print(f"{settings()['server'] or 'the server'} doesn't answer, trying {server['host']}", flush=True)
        write(SETTINGS, now | {"server": server["host"]})
        apply(settings())
        if answers():
            return
    raise SystemExit(f"rig-vpn: no server in {now['city']} answers. What's in the VPN has no internet until one does")


def status() -> dict:
    now = settings()
    servers = read(RELAYS) or []
    places = {r["city"]: r["place"] for r in servers}
    return {
        "ready": DEVICE.exists(),
        "mode": now["mode"],
        "city": now["city"],
        "place": places.get(now["city"], now["city"]),
        "server": now["server"],
        "exit_node": now["exit_node"],
        "answered": handshake_age() if now["mode"] != "off" else None,
        "places": dict(sorted(places.items())),
    }


def main() -> None:
    p = argparse.ArgumentParser(prog="rig-vpn", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="do")
    for name in ("login", "logout", "up", "watch", "json"):
        sub.add_parser(name)
    sub.add_parser("mode").add_argument("mode", choices=MODES)
    sub.add_parser("city").add_argument("city", nargs="?")
    sub.add_parser("exit-node").add_argument("on", choices=("on", "off"))
    a = p.parse_args()
    if os.geteuid():
        raise SystemExit("rig-vpn: as root (ssh root@rig rig-vpn)")
    if a.do == "mode":
        change(mode=a.mode)
    elif a.do == "city" and a.city:
        if settings()["mode"] == "off":
            pick(relays(), a.city)
            write(SETTINGS, settings() | {"city": a.city})
        else:
            change(city=a.city)
    elif a.do == "city":
        for city, place in sorted({r["city"]: r["place"] for r in relays()}.items()):
            print(f"{city:<8} {place}")
    elif a.do == "exit-node":
        write(SETTINGS, settings() | {"exit_node": a.on == "on"})
        apply(settings())
    elif a.do == "json":
        print(json.dumps(status()))
    elif a.do == "up":
        apply(settings())
    elif a.do in ("login", "logout", "watch"):
        {"login": login, "logout": logout, "watch": watch}[a.do]()
    else:
        s = status()
        if not s["ready"]:
            sys.exit("Not signed in: ssh -t root@rig rig-vpn login")
        print(f"mode {s['mode']}, {s['place']}" + (f", {s['server']}, answered {s['answered']} s ago" if s["mode"] != "off" else ""))
        print(f"exit-node traffic: {'in the VPN too' if s['exit_node'] else 'around it'}; always around it: {', '.join(CONFIG['direct'])}")


if __name__ == "__main__":
    main()
