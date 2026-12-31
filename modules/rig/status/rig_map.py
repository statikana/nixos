"""What there is on the rig: services, ports, timers, users, versions (map.nix says why).

    rig-map            all of it
    rig-map WORD...    only the lines with one of these words: a service, a user, a port, a file
    rig-map --json     for programs

Every few minutes rig-map.service (root, `--write`) puts together what the configuration says
($RIG_MAP_DECLARED, map.nix) and what the running system says, in /run/rig-status/map.json. This
command and peckhamr.com/status/map/ only read that.
"""

from __future__ import annotations

import ipaddress
import json
import os
import pwd
import re
import subprocess
import sys
import time

OUT = os.environ.get("RIG_MAP_FILE", "/run/rig-status/map.json")
SHOW = "Id,Description,LoadState,ActiveState,SubState,Type,User,RemainAfterExit,ActiveEnterTimestampMonotonic"
TAILNET = [ipaddress.ip_network("100.64.0.0/10"), ipaddress.ip_network("fd7a:115c:a1e0::/48")]


def run(*cmd: str) -> str:
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=20).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def load(text: str, otherwise):
    try:
        return json.loads(text)
    except ValueError:
        return otherwise


def read(path: str) -> str:
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return ""


# --- what the running system says


def units(names: list[str]) -> dict[str, dict]:
    """systemd's own words about each unit that exists."""
    out = {}
    for block in run("systemctl", "show", "-p", SHOW, *(f"{n}.service" for n in names)).split("\n\n"):
        u = dict(line.split("=", 1) for line in block.splitlines() if "=" in line)
        if u.get("LoadState") == "loaded":
            out[u["Id"].removesuffix(".service")] = u
    return out


def service_of(cgroup: str) -> tuple[str, str | None] | None:
    """The service a process belongs to, and whose it is if it's a person's. None: something somebody
    started by hand, which comes and goes."""
    parts = cgroup.strip().split("/")
    if not parts[-1].endswith(".service"):
        parts = parts[:-1]  # a service may have groups of its own below it
    if not parts or not parts[-1].endswith(".service") or parts[-1].startswith("user@"):
        return None
    person = next((m[1] for p in parts if (m := re.fullmatch(r"user@(\d+)\.service", p))), None)
    return parts[-1].removesuffix(".service"), person


def reach(address: str, port: int, open_at_home: list[int]) -> str:
    """Who gets to a port, by the address it listens on and what the firewall lets in."""
    address = address.partition("%")[0].strip("[]")
    if address != "*":
        ip = ipaddress.ip_address(address)
        if ip.is_loopback:
            return "rig"
        if any(ip in net for net in TAILNET if net.version == ip.version):
            return "tailnet"
    return "home" if port in open_at_home else "tailnet"  # the firewall trusts Tailscale


def listeners(ss: str, open_at_home: list[int], cgroup_of) -> dict[tuple[str, str | None], dict[int, str]]:
    """service -> its TCP ports and who gets to each. The widest counts when it listens twice."""
    order = ["rig", "tailnet", "home"]
    out: dict[tuple[str, str | None], dict[int, str]] = {}
    for line in ss.splitlines():
        cols = line.split()
        pid = re.search(r"pid=(\d+)", line)
        if len(cols) < 4 or not pid:
            continue
        address, _, port = cols[3].rpartition(":")
        who = service_of(cgroup_of(pid[1]))
        if who is None:
            continue
        now = reach(address, int(port), open_at_home)
        if now == "rig" and 32768 <= int(port) <= 60999:
            continue  # handed out by the system for a while, like Ollama's to each model it runs
        ports = out.setdefault(who, {})
        ports[int(port)] = max(ports.get(int(port), "rig"), now, key=order.index)
    return out


def serves(status: dict) -> dict[int, str]:
    """`tailscale serve`: local port -> the address on the tailnet that leads there."""
    out = {}
    for host, web in status.get("Web", {}).items():
        for handler in web.get("Handlers", {}).values():
            target = re.search(r":(\d+)/?$", handler.get("Proxy", ""))
            if target:
                out[int(target[1])] = "https://" + host.removesuffix(":443")
    return out


# --- both together


def services(declared: dict, live: dict, ports: dict, addresses: dict[int, str], timers: list[dict], boot: float) -> list[dict]:
    timer_of = {t["activates"].removesuffix(".service"): t for t in timers}
    walls, root_only = declared["walls"], declared["root_only"]

    def port_rows(name: str, person: str | None) -> list[dict]:
        rows = []
        for port, who in sorted(ports.get((name, person), {}).items()):
            if name == "tailscaled":  # its ports are the addresses of what's behind them, and some for itself
                continue
            row = {"port": port, "reach": who}
            if port in addresses:
                row["address"] = addresses[port]
            if port in root_only:
                row["root_only"] = True
            rows.append(row)
        return rows

    out = []
    for name, u in sorted(live.items()):
        t = timer_of.get(name)
        since = int(u.get("ActiveEnterTimestampMonotonic") or 0) / 1e6
        user = u.get("User") or "root"
        out.append(
            {
                "name": name,
                "what": u["Description"],
                "kind": "timer" if t else "once" if u.get("Type") == "oneshot" or u.get("SubState") == "exited" else "always",
                "state": u["ActiveState"],
                "since": int((boot + since) * 1000) if since and u["ActiveState"] == "active" else None,
                "user": user,
                "files": declared["modules"].get(name, []),
                "ports": port_rows(name, None),
                "may_reach": walls.get(user),
                **({"last": t["last"] // 1000 if t.get("last") else None, "next": t["next"] // 1000 if t.get("next") else None} if t else {}),
            }
        )
    for name, person in ports:
        if person is not None:
            who = pwd.getpwuid(int(person)).pw_name
            out.append({"name": name, "what": f"Runs while {who} is signed in", "kind": "always", "state": "active", "since": None, "user": who, "files": declared["modules"].get(name, []), "ports": port_rows(name, person), "may_reach": None})
    return out


def users(declared: dict, all_services: list[dict], shells: dict[str, str]) -> list[dict]:
    known = {"root": {"files": [], "what": "Everything", "key": False, "groups": ["root"]}, **declared["users"]}
    out = []
    for name, u in known.items():
        runs = [s["name"] for s in all_services if s["user"] == name]
        shell = shells.get(name, "")
        out.append(
            {
                "name": name,
                "what": u["what"],
                "signs_in": bool(shell) and not shell.endswith(("nologin", "/false")),
                "key": u["key"],
                "groups": u["groups"],
                # root runs whatever has no user of its own
                "runs": [] if name == "root" else runs,
                "may_reach": declared["walls"].get(name),
                "files": u["files"],
            }
        )
    return sorted(out, key=lambda u: (not u["signs_in"], u["name"]))


def versions(declared: dict) -> list[dict]:
    d = dict(declared["versions"])
    site = load(read("/var/lib/peckhamr-deploy/state.json"), {})
    system = "/nix/var/nix/profiles/system"
    generation = re.search(r"system-(\d+)-link", os.readlink(system) if os.path.islink(system) else "")
    out = [
        {"name": "NixOS", "version": d.pop("nixos"), **({"note": f"generation {generation[1]}", "since": int(os.lstat(system).st_mtime * 1000)} if generation else {})},
        {"name": "Linux", "version": os.uname().release},
        {"name": "NVIDIA driver", "version": d.pop("nvidia")},
        {"name": "peckhamr.com", "version": (site.get("live") or "?")[:7]},
        {"name": "Magic", "version": read("/nix/var/nix/profiles/magic/revs") or "as the system was built"},
    ]
    return out + [{"name": name, "version": rev} for name, rev in sorted(d.items())]


def collect(declared: dict) -> dict:
    home = declared["open_at_home"]
    ports = listeners(run("ss", "-Hltnp"), home["tcp"], lambda pid: read(f"/proc/{pid}/cgroup"))
    timers = load(run("systemctl", "list-timers", "--all", "-o", "json"), [])
    names = sorted({*declared["modules"], *(name for name, person in ports if person is None)})
    with open("/proc/uptime") as f:
        boot = time.time() - float(f.read().split()[0])
    addresses = serves(load(run("tailscale", "serve", "status", "--json"), {}))
    listed = services(declared, units(names), ports, addresses, timers, boot)
    return {
        "at": int(time.time() * 1000),
        "services": listed,
        "users": users(declared, listed, {p.pw_name: p.pw_shell for p in pwd.getpwall()}),
        "open_at_home": home,
        "versions": versions(declared),
    }


# --- to read


REACH = {"rig": "the rig only", "tailnet": "Tailscale", "home": "home and Tailscale"}


def port_text(p: dict) -> str:
    who = "root only" if p.get("root_only") else REACH[p["reach"]]
    return f"{p['port']} ({who}{', ' + p['address'] if 'address' in p else ''})"


def wall_text(ports: list[int] | None) -> str:
    if ports is None:
        return ""
    return "connects only to the internet" + (f" and {', '.join(map(str, ports))} here" if ports else "")


def file_text(files: list[str]) -> str:
    return files[0] + (f" (and {len(files) - 1} more)" if len(files) > 1 else "") if files else "(nixpkgs)"


def when(ms: int | None, now: float) -> str:
    if not ms:
        return "?"
    s = abs(ms / 1000 - now)
    return f"{s / 86400:.0f} d" if s > 2 * 86400 else f"{s / 3600:.0f} h" if s > 5400 else f"{s / 60:.0f} min"


def as_text(m: dict, words: list[str], now: float) -> str:
    out: list[str] = []

    def section(title: str, rows: list[list[str]]) -> None:
        shown = [r for r in rows if not words or any(w.lower() in " ".join(r).lower() for w in words)]
        if not shown:
            return
        widths = [max(len(r[i]) for r in shown) for i in range(len(shown[0]) - 1)]
        out.append(f"\n{title}")
        out.extend(("  " + "  ".join([*(c.ljust(w) for c, w in zip(r, widths)), r[-1]])).rstrip() for r in shown)

    def row(s: dict) -> list[str]:
        more = [", ".join(map(port_text, s["ports"])), wall_text(s["may_reach"])]
        return [s["name"], s["state"], s["user"], file_text(s["files"]), "; ".join([s["what"], *filter(None, more)])]

    by = {k: [s for s in m["services"] if s["kind"] == k] for k in ("always", "timer", "once")}
    section("Always running", [row(s) for s in by["always"]])
    section("By the clock", [[s["name"], f"{when(s['last'], now)} ago", f"in {when(s['next'], now)}", file_text(s["files"]), s["what"]] for s in by["timer"]])
    section("When something asks for it, or at the start", [row(s) for s in by["once"]])
    section(
        "Users",
        [[u["name"], "signs in" if u["signs_in"] else "", ", ".join(g for g in u["groups"] if g != u["name"]), "; ".join(filter(None, [u["what"], u["runs"] and "runs " + ", ".join(u["runs"]), wall_text(u["may_reach"])]))] for u in m["users"]],
    )
    section("Versions", [[v["name"], v["version"], v.get("note", "")] for v in m["versions"]])
    if not words:
        o = m["open_at_home"]
        out.append(f"\nOpen on the home network: TCP {', '.join(map(str, o['tcp'])) or 'none'}, UDP {', '.join(map(str, o['udp'])) or 'none'}. As it was {when(m['at'], now)} ago.")
    return "\n".join(out).strip("\n") or "rig-map: nothing with that in it"


def main(args: list[str]) -> int:
    if args == ["--write"]:
        with open(os.environ["RIG_MAP_DECLARED"]) as f:
            found = collect(json.load(f))
        with open(OUT + ".tmp", "w") as f:
            json.dump(found, f)
        os.chmod(OUT + ".tmp", 0o644)
        os.replace(OUT + ".tmp", OUT)
        return 0
    if args and args[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0
    text = read(OUT)
    if not text:
        print(f"rig-map: no {OUT} yet. On the rig: systemctl start rig-map", file=sys.stderr)
        return 1
    print(text if args == ["--json"] else as_text(json.loads(text), args, time.time()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
