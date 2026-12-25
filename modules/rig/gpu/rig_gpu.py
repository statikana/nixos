"""Who has the rig's GPU.

Games and reservations come first. While either has it, local AI (Ollama) is stopped, which frees
its memory and makes a question fail fast instead of stuttering the game, and the job runner puts
its work back in the queue and waits (modules/rig/site/runner.nix).

    gpu                    what's on it, and who has it until when
    gpu reserve 3h [WHY]   keep it free for your own work, a day at most
    gpu release            give it back early
    gpu run CMD...         wait for your turn, then run CMD with the GPU to itself (-w WHY: a name for it)

The same from the phone: peckhamr.com/status. `gpu guard` is the service that makes it so
(rig-gpu.service, as root). It all happens through files in /run/rig-gpu:

    held              there while someone has it: {"by": "game" | "reservation", "why", "since", "until"}
    game              there while a game streams; site updates and speed tests wait for that too
    ask/reserve.json  what is asked for, by this command or the site, so the guard takes nothing in
                      it on trust: {"until", "why", "since"}, or {"pid", "born", ...} for `gpu run`
    ask/turn          lock: one `gpu run` at a time

Times are in milliseconds, as the site counts them.
"""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import pwd
import re
import subprocess
import sys
import time
from pathlib import Path

DIR = Path(os.environ.get("RIG_GPU_DIR", "/run/rig-gpu"))
HELD, GAME, ASK, TURN = DIR / "held", DIR / "game", DIR / "ask/reserve.json", DIR / "ask/turn"
DAY = 24 * 3600 * 1000
QUIET_S = 30  # a stream that reconnects within this is still the same one


def now_ms() -> int:
    return int(time.time() * 1000)


def read(path: Path) -> dict | None:
    try:
        d = json.loads(path.read_text())
    except (OSError, ValueError):
        return None
    return d if isinstance(d, dict) else None


def write(path: Path, data: dict) -> None:
    tmp = path.with_name(f"{path.name}.{os.getpid()}")
    tmp.write_text(json.dumps(data))
    tmp.chmod(0o664)
    tmp.replace(path)


def born(pid: int) -> int | None:
    """When a process started, in clock ticks since boot: with its number, that names it for good."""
    try:
        return int(Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()[19])
    except (OSError, ValueError, IndexError):
        return None


def smi(query: str, fields: str) -> list[list[str]]:
    try:
        out = subprocess.run(["nvidia-smi", f"--query-{query}={fields}", "--format=csv,noheader,nounits"], capture_output=True, text=True, timeout=20).stdout
    except (OSError, subprocess.SubprocessError):
        return []
    return [[c.strip() for c in line.split(",")] for line in out.splitlines() if line.strip()]


# ---- the guard ----


def reservation(now: int) -> dict | None:
    """The reservation in force. One that's over, or that nobody could mean, is thrown away."""
    ask = read(ASK)
    try:
        asked = int(ASK.stat().st_mtime * 1000)
    except OSError:
        return None
    ask = ask or {}
    num = lambda v: int(v) if isinstance(v, (int, float)) and abs(v) < 1e15 else 0  # noqa: E731
    who = {"by": "reservation", "why": re.sub(r"[^\w .,:+()/'-]", "", str(ask.get("why") or ""))[:80].strip(), "since": min(num(ask.get("since")) or asked, asked)}
    if isinstance(ask.get("pid"), int):
        if born(ask["pid"]) is not None and born(ask["pid"]) == ask.get("born"):
            return {**who, "until": None}
        then = ask.get("then")  # the reservation it ran inside of
        if isinstance(then, dict) and num(then.get("until")) > now and "pid" not in then:
            write(ASK, then)
            return reservation(now)
    elif now < num(ask.get("until")) and now < asked + DAY:
        return {**who, "until": min(num(ask["until"]), asked + DAY)}
    ASK.unlink(missing_ok=True)
    return None


class Stream:
    """Whether a game is streaming: Sunshine then has an NVENC session open."""

    def __init__(self) -> None:
        self.last = time.monotonic() if GAME.exists() else -QUIET_S

    def look(self) -> bool:
        sessions = smi("gpu", "encoder.stats.sessionCount")
        if sessions and sessions[0][0].isdigit() and int(sessions[0][0]) > 0:
            self.last = time.monotonic()
        on = time.monotonic() - self.last < QUIET_S
        if on != GAME.exists():
            GAME.touch() if on else GAME.unlink(missing_ok=True)
            print("a game is streaming" if on else "the stream is over", flush=True)
        return on


def settle(held: dict | None, game: bool, now: int, ollama) -> dict | None:
    """One look at who should have the GPU, acting on any change. Returns who has it."""
    mine = {"by": "game", "why": "", "since": held["since"] if held and held["by"] == "game" else now, "until": None} if game else reservation(now)
    if mine == held:
        return held
    if mine:
        write(HELD, mine)  # before Ollama stops: the runner looks at this to tell why its model went away
        if not held:
            print(f"held: {mine['by']} {mine['why']}".strip() + ". Stopping Ollama", flush=True)
            ollama("stop")
    else:
        HELD.unlink(missing_ok=True)
        print("free again. Starting Ollama", flush=True)
        ollama("start")
    return mine


def guard() -> None:
    systemctl = lambda what: subprocess.run(["systemctl", what, "ollama.service"], check=False)  # noqa: E731
    held, stream, game = read(HELD), Stream(), False
    for tick in range(1 << 62):
        if tick % 5 == 0:
            game = stream.look()
        held = settle(held, game, now_ms(), systemctl)
        # Something else may have started it (a rebuild of the system does).
        if held and tick % 30 == 0 and subprocess.run(["systemctl", "is-active", "-q", "ollama.service"]).returncode == 0:
            systemctl("stop")
        time.sleep(1)


# ---- the command ----


def duration(text: str) -> int:
    m = re.fullmatch(r"(?:(\d+(?:\.\d+)?)h)?(?:(\d+)m(?:in)?)?", text.strip().lower())
    ms = int((float(m[1] or 0) * 60 + int(m[2] or 0)) * 60_000) if m else 0
    if ms <= 0:
        raise argparse.ArgumentTypeError("like 3h, 90m or 1h30m")
    return min(ms, DAY)


def clock(ms: int) -> str:
    return time.strftime("%a %H:%M", time.localtime(ms / 1000))


def said(held: dict) -> str:
    if held["by"] == "game":
        return f"a game is streaming, since {clock(held['since'])}"
    return f"reserved{' for ' + held['why'] if held['why'] else ''}, {'until ' + clock(held['until']) if held['until'] else 'until it ends'}"


def show() -> None:
    for name, util, used, total, temp, watts in smi("gpu", "name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw"):
        print(f"{name}: {util}% busy, {int(used) / 1024:.1f} of {int(total) / 1024:.1f} GB, {temp} °C, {float(watts):.0f} W")
    held = read(HELD)
    print(f"Held: {said(held)}. Local AI is off and jobs wait." if held else "Free: local AI and the site's jobs use it when they need it.")
    for pid, mb, path in smi("compute-apps", "pid,used_memory,process_name"):
        try:
            user = pwd.getpwuid(os.stat(f"/proc/{pid}").st_uid).pw_name
        except (OSError, KeyError):
            user = "?"
        print(f"  {os.path.basename(path)[:40]:40} {user:10} {mb:>6} MB  (pid {pid})")
    print("The queue of jobs: https://peckhamr.com/status")


def reserve(how_long: int, why: str) -> None:
    held = read(HELD)
    if held and held["by"] == "reservation" and not held["until"]:
        sys.exit(f"gpu: {said(held)} (gpu run)")
    now = now_ms()
    write(ASK, {"until": now + how_long, "why": why, "since": now})
    print(f"Yours until {clock(now + how_long)}. Local AI stops and jobs wait. `gpu release` gives it back.")


def run(cmd: list[str], why: str) -> None:
    # Kept open into CMD, which takes this process's place: its end is what gives the GPU back.
    turn = os.open(TURN, os.O_RDWR | os.O_CREAT, 0o664)
    os.set_inheritable(turn, True)
    try:
        fcntl.flock(turn, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        print("gpu: another `gpu run` has it; waiting for it to end", file=sys.stderr)
        fcntl.flock(turn, fcntl.LOCK_EX)
    if GAME.exists():
        print("gpu: a game is streaming; waiting for it to end", file=sys.stderr)
        while GAME.exists():
            time.sleep(5)
    before = read(ASK)
    ask = {"pid": os.getpid(), "born": born(os.getpid()), "why": why or os.path.basename(cmd[0]), "since": now_ms()}
    write(ASK, {**ask, "then": before} if before and "pid" not in before else ask)
    # Ollama and the runner's job let go within seconds. Whoever else is on it stays.
    for _ in range(60):
        used = smi("gpu", "memory.used")
        if HELD.exists() and used and int(used[0][0]) < 2000:
            break
        time.sleep(1)
    try:
        os.execvp(cmd[0], cmd)
    except OSError as e:
        sys.exit(f"gpu: {cmd[0]}: {e.strerror}")


def main() -> None:
    p = argparse.ArgumentParser(prog="gpu", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="do")
    r = sub.add_parser("reserve", help="keep it free for your own work")
    r.add_argument("how_long", type=duration, help="3h, 90m, 1h30m")
    r.add_argument("why", nargs="*")
    sub.add_parser("release", help="give it back early")
    x = sub.add_parser("run", help="wait for your turn, then run a command with the GPU to itself")
    x.add_argument("-w", "--why", default="")
    x.add_argument("cmd", nargs=argparse.REMAINDER)
    sub.add_parser("guard", help="the service")
    a = p.parse_args()
    try:
        if a.do == "guard":
            guard()
        elif a.do == "reserve":
            reserve(a.how_long, " ".join(a.why))
        elif a.do == "release":
            ASK.unlink(missing_ok=True)
        elif a.do == "run":
            cmd = a.cmd[1:] if a.cmd[:1] == ["--"] else a.cmd
            run(cmd, a.why) if cmd else x.error("which command?")
        else:
            show()
    except PermissionError as e:
        sys.exit(f"gpu: {e.filename}: only for members of the rig-gpu group (a new sign-in picks that up)")


if __name__ == "__main__":
    main()
