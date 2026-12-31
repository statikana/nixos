"""Measure what fills the rig's disks, for the storage page at peckhamr.com/status/storage.

Run as root every few hours by rig-storage.timer (modules/rig/status/status.nix); writes
/run/rig-status/storage.json, which the site only reads (src/lib/server/status/storage.ts there).

On btrfs a file's size isn't what it takes: files are compressed, and snapshots share blocks with
the files they were taken of. So sizes there come from compsize, which counts every block on the
disk once. What a set of snapshots costs = (live files + snapshots) - live files.
"""

from __future__ import annotations

import glob
import json
import os
import re
import subprocess
import time

OUT = os.environ.get("RIG_STORAGE_FILE", "/run/rig-status/storage.json")

# What to show inside each file system, by where it's mounted: (label, paths, list what's inside).
# "Everything else" is what's left of the used space.
AREAS: dict[str, list[tuple[str, list[str], bool]]] = {
    "/": [
        ("NixOS and its programs", ["/nix/store"], False),
        ("AI models (Ollama)", ["/var/lib/private/ollama"], False),
        ("Chat (Open WebUI)", ["/var/lib/private/open-webui"], False),
        ("ryan's home folder", ["/home/ryan"], True),
        ("The vault", ["/srv/vault"], True),
        ("Old versions of notes", ["/var/lib/vault"], False),
        ("The site's databases", ["/var/lib/peckhamr/db"], True),
        ("Database copies before updates", ["/var/lib/peckhamr-deploy"], False),
        ("Magic: cards and games", ["/var/lib/magic"], False),
        ("Logs", ["/var/log"], False),
    ],
    "/srv/hdd": [
        ("Cosmo", ["/srv/cosmo"], True),
        ("The site's own files", ["/var/lib/peckhamr/files"], True),
        ("Shows and films", ["/srv/media"], True),
    ],
}
# Snapshots: (label, the live files, where the snapshots are, how long they're kept)
SNAPSHOTS = [
    ("Cosmo, hourly and daily", ["/srv/cosmo"], "/srv/hdd/snapshots/@cosmo.*", "a day of hourly ones, 30 daily"),
    ("The vault", ["/srv/vault"], "/srv/vault-snapshots/*", "2 days of hourly ones, 60 daily"),
]
# Things that only wait for someone to say they can go.
LEFTOVERS = [
    ("/var/lib/peckhamr/files/.before-plain-folders", "the index from before files were plain folders (2026-12-24)"),
    ("/srv/hdd/snapshots/@peckhamr-files.before-plain-folders", "the way back from that change"),
    ("/var/lib/peckhamr/files/drive", "copies of Cosmo's files from before it was a real folder"),
    ("/root/before-real-folder", "the way back from Cosmo becoming a real folder"),
    ("/var/lib/peckhamr/db/auth.sqlite", "merged into site.sqlite (2026-12-25)"),
    ("/var/lib/peckhamr/db/drive.sqlite", "merged into site.sqlite (2026-12-25)"),
    ("/var/lib/peckhamr/db/notes.sqlite", "became index.sqlite and part of site.sqlite (2026-12-25)"),
    ("/var/lib/peckhamr/db/magic.sqlite", "the old Magic engine's database"),
    ("/home/ryan/old-steam-disk-saves", "game saves from the wiped steam disk"),
    ("/home/ryan/Documents/auto", "the archived Auto Suite: old models, and lectures that are in Cosmo too"),
    ("/mnt/code/$RECYCLE.BIN", "the Windows recycle bin on the code partition"),
]
# Where single big files are worth pointing out.
BIG_IN = ["/srv/cosmo", "/home/ryan"]
BIG = 500 * 1024 * 1024


def run(*cmd: str, timeout: int = 1800) -> str:
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def on_btrfs(path: str) -> bool:
    return run("stat", "-f", "-c", "%T", path).strip() == "btrfs"


def compsize(paths: list[str]) -> int:
    """Bytes these take on a btrfs disk together, each block once (compression and sharing counted)."""
    there = [p for p in paths if os.path.exists(p)]
    m = re.search(r"^TOTAL\s+\S+\s+(\d+)", run("compsize", "-b", "-x", *there), re.M) if there else None
    return int(m[1]) if m else 0


def du(path: str) -> int:
    out = run("du", "-x", "-s", "-B1", path).split()
    return int(out[0]) if out else 0


def size(path: str) -> int:
    return compsize([path]) if on_btrfs(path) else du(path)


def adds(paths: list[str], before: list[str]) -> int:
    """What these take on top of `before`: blocks they share with it are its."""
    return max(0, compsize(before + paths) - compsize(before)) if before else compsize(paths)


def children(path: str, total: int | None = None, before: list[str] = [], limit: int = 12) -> list[dict]:
    """The biggest things directly inside a folder; the small rest as one. They add up to `total`."""
    if on_btrfs(path):
        inside = sorted(((compsize([e.path]), e.name, e.path) for e in os.scandir(path) if e.is_dir(follow_symlinks=False) or e.is_file(follow_symlinks=False)), reverse=True)
        top, seen = [], list(before)
        for _, name, p in inside[:limit]:
            top.append((name, adds([p], seen)))
            seen.append(p)
        more, rest = len(inside) - limit, (total or 0) - sum(b for _, b in top)
    else:  # NTFS: one pass is far quicker than one per folder
        sizes = []
        for line in run("du", "-x", "-B1", "-d1", "-a", path).splitlines():
            n, _, p = line.partition("\t")
            if p and p != path:
                sizes.append((os.path.basename(p), int(n)))
        sizes.sort(key=lambda s: -s[1])
        top, more, rest = sizes[:limit], len(sizes) - limit, sum(b for _, b in sizes[limit:])
    out = [{"name": n, "bytes": b} for n, b in sorted(top, key=lambda t: -t[1]) if b > 0]
    return out + ([{"name": f"{more} more", "bytes": rest}] if more > 0 and rest > 0 else [])


def usage(mount: str) -> tuple[int, int, int]:
    v = os.statvfs(mount)
    total = v.f_blocks * v.f_frsize
    return total, total - v.f_bfree * v.f_frsize, v.f_bavail * v.f_frsize


def disks() -> list[dict]:
    """Every disk and partition, mounted or not, with what fills the ones that are mounted."""
    tree = json.loads(run("lsblk", "-J", "-b", "-o", "NAME,TYPE,SIZE,FSTYPE,LABEL,MODEL,MOUNTPOINTS,UUID") or '{"blockdevices": []}')
    out, seen = [], set()
    for d in tree["blockdevices"]:
        if d["type"] != "disk" or d["name"].startswith(("zram", "loop")):
            continue
        parts = []
        for p in d.get("children") or []:
            mounts = [m for m in p.get("mountpoints") or [] if m]
            # The shortest path is where the whole file system is ("/", "/srv/hdd"), not a subvolume of it.
            mount = min(mounts, key=lambda m: (m not in AREAS, len(m))) if mounts else None
            part = {"name": p["name"], "label": p.get("label") or "", "fs": p.get("fstype") or "", "size": p["size"], "mount": mount}
            if mount and p.get("uuid") not in seen:
                seen.add(p.get("uuid"))
                part["total"], part["used"], part["free"] = usage(mount)
                part["areas"] = areas(mount, part["used"])
            elif not mount and p.get("uuid") in seen | {x.get("uuid") for y in tree["blockdevices"] for x in y.get("children") or [] if x.get("mountpoints") and any(x["mountpoints"])}:
                part["part_of"] = p.get("label")  # the other half of a btrfs over two partitions
            parts.append(part)
        out.append({"name": d["name"], "model": (d.get("model") or "").strip(), "size": d["size"], "parts": parts})
    return out


def areas(mount: str, used: int) -> list[dict]:
    if mount not in AREAS:
        return [{"label": c["name"], "bytes": c["bytes"], "inside": []} for c in children(mount)]
    out: list[dict] = []
    before: list[str] = []
    for label, paths, look_in in AREAS[mount]:
        there = [p for p in paths if os.path.exists(p)]
        if there:
            takes = adds(there, before)
            out.append({"label": label, "path": there[0], "bytes": takes, "inside": children(there[0], takes, before) if look_in else []})
            # On the hard disk, Studio's jobs are made from copies of Cosmo's files that share their
            # blocks: those are Cosmo's. (On the NVMe nothing is shared between areas, and asking
            # would read the whole Nix store again for each.)
            if mount == "/srv/hdd":
                before += there
    return out


def snapshots() -> list[dict]:
    out = []
    for label, live, pattern, kept in SNAPSHOTS:
        snaps = sorted(glob.glob(pattern))
        if snaps:
            out.append({"label": label, "count": len(snaps), "kept": kept, "bytes": max(0, compsize(live + snaps) - compsize(live))})
    return out


def biggest(limit: int = 15) -> list[dict]:
    found = []
    for root in BIG_IN:
        for line in run("find", root, "-xdev", "-type", "f", "-size", f"+{BIG // 1024}k", "-printf", "%s\t%p\n").splitlines():
            n, _, p = line.partition("\t")
            found.append({"path": p, "bytes": int(n)})
    return sorted(found, key=lambda f: -f["bytes"])[:limit]


def leftovers() -> list[dict]:
    return [{"path": p, "why": why, "bytes": size(p)} for p, why in LEFTOVERS if os.path.exists(p)]


def main() -> None:
    started = time.time()
    data = {
        "at": int(started * 1000),
        "disks": disks(),
        "snapshots": snapshots(),
        "biggest": biggest(),
        "leftovers": leftovers(),
        "generations": len(glob.glob("/nix/var/nix/profiles/system-*-link")),
    }
    data["took_s"] = round(time.time() - started)
    tmp = OUT + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.chmod(tmp, 0o644)
    os.replace(tmp, OUT)


if __name__ == "__main__":
    main()
