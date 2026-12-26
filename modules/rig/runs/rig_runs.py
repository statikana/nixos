"""Ryan's own scripts and a few commands, started from peckhamr.com/status/runs/ (over Tailscale only).

A script is a folder in Cosmo, Runs/<name>/, with a run.sh or run.py in it. This service (root, rig-runs.service)
starts it as its own user in a sandbox (runs.nix): that folder, the internet and the GPU, nothing else.

The site asks by leaving a file in /run/rig-runs/ask, and may be wrong or taken over, so nothing in
one is taken on trust:

    {"do": "start", "run": NAME, "sha256": of the script he was shown, "gpu": bool, "steps_aside": bool, "every": "" | "hour" | "day"}
    {"do": "stop" | "pause" | "go_on", "id": ID}
    {"do": "forget", "run": NAME}        no longer every hour or day
    {"do": "command", "name": one of COMMANDS}

and by touching ask/wanted while something he asked for by hand waits for the GPU.

Who goes first: a game, always. A GPU run is stopped for it (SIGTERM, and 20 seconds to save) and started
again when it's over. The same for what's `wanted`, unless the run was started with steps_aside off. A
script that should go on where it was has to save its work in its folder, and look there when it starts.
RUN_ATTEMPT says the how-manieth start it is.

What there is to know is in /var/lib/rig-runs, which the site can read: state.json, and <id>.log.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import secrets
import subprocess
import time
from pathlib import Path

FOLDER = Path(os.environ.get("RIG_RUNS_FOLDER", "/srv/cosmo/Runs"))
STATE = Path(os.environ.get("RIG_RUNS_STATE", "/var/lib/rig-runs"))
ASK = Path(os.environ.get("RIG_RUNS_ASK", "/run/rig-runs/ask"))
GPU = Path(os.environ.get("RIG_GPU_DIR", "/run/rig-gpu"))
USER, OWNER = "rig-run", "peckhamr"

NAME = re.compile(r"[\w][\w .()+-]{0,79}")
ID = re.compile(r"[0-9a-z]{6,20}")
SCRIPTS = {"run.sh": "bash", "run.py": "python3"}
OPEN = {"waiting", "running", "aside", "paused"}
EVERY = {"hour": 3600, "day": 86400}
KEEP = 60  # runs that are over
LOG_MAX, LOG_KEEP = 20_000_000, 4_000_000
AT_ONCE = 3
WANTED_S = 30
STOP_S = 20

RESTART = {
    "restart-site": ["peckhamr.service", "peckhamr-public.service"],
    "restart-magic": ["magic.service"],
    "restart-courses": ["courses.service"],
    "restart-ai": ["ollama.service"],
    "restart-chat": ["open-webui.service", "chat-tools.service"],
    "restart-jobs": ["rig-runner.service"],
}
COMMANDS = {**{name: [["systemctl", "restart", *units]] for name, units in RESTART.items()}, "reboot": [["systemctl", "reboot"]]}


def sh(*cmd: str, check: bool = False) -> str:
    return subprocess.run(cmd, check=check, stdout=subprocess.PIPE, text=True).stdout.strip()


def unit(run: dict) -> str:
    return f"rig-run-{run['id']}.service"


def read(path: Path) -> dict:
    try:
        d = json.loads(path.read_text())
    except (OSError, ValueError):
        return {}
    return d if isinstance(d, dict) else {}


def fresh(path: Path, seconds: float) -> bool:
    try:
        return time.time() - path.stat().st_mtime < seconds
    except OSError:
        return False


def script_of(name: object) -> tuple[Path, str, str]:
    """The folder, its script and the script's hash. Raises if there's anything odd about any of them."""
    if not isinstance(name, str) or not NAME.fullmatch(name):
        raise ValueError("no such run")
    folder = FOLDER / name
    if folder.is_symlink() or not folder.is_dir() or folder.resolve() != FOLDER.resolve() / name:
        raise ValueError("no such run")
    for script in SCRIPTS:
        try:
            fd = os.open(folder / script, os.O_RDONLY | os.O_NOFOLLOW)
        except OSError:
            continue
        with os.fdopen(fd, "rb") as f:
            return folder, script, hashlib.sha256(f.read(5_000_000)).hexdigest()
    raise ValueError("there's no run.sh or run.py in it")


class Machine:
    """What touches the system, apart so the tests can put their own in place."""

    def start(self, run: dict) -> None:
        folder, script, sha = script_of(run["run"])
        if sha != run["sha256"]:
            raise ValueError("the script changed since it was started")
        # Its user may write here, and what it makes stays Cosmo's.
        sh("setfacl", "-R", "-P", "-m", f"u:{USER}:rwX,d:u:{USER}:rwx,d:u:{OWNER}:rwx", "--", str(folder), check=True)
        props = json.loads(Path(os.environ["RIG_RUNS_SANDBOX"]).read_text())
        devices = ["DevicePolicy=closed", "DeviceAllow=char-nvidia rw", "DeviceAllow=char-nvidia-uvm rw", "DeviceAllow=char-nvidia-frontend rw", "DeviceAllow=char-nvidia-caps rw"] if run["gpu"] else ["PrivateDevices=yes"]
        log = STATE / f"{run['id']}.log"
        os.close(os.open(log, os.O_WRONLY | os.O_CREAT, 0o640))  # made here, so the site may read it
        # It stays when it ends well, so there's an ending to look at.
        cmd = ["systemd-run", "--quiet", "--remain-after-exit", f"--unit={unit(run)}", f"--description={run['run']} (Runs in Cosmo)", f"--uid={USER}", f"--gid={USER}"]
        cmd += [f"--property={p}" for p in [*props, *devices, f'BindPaths="{folder}":/srv/run', "WorkingDirectory=/srv/run", f"StandardOutput=append:{log}", f"StandardError=append:{log}", f"TimeoutStopSec={STOP_S}"]]
        cmd += [f"--setenv=RUN_NAME={run['run']}", f"--setenv=RUN_ATTEMPT={run['starts'] + 1}", "--setenv=PYTHONUNBUFFERED=1"]
        subprocess.run([*cmd, "--", SCRIPTS[script], script], check=True, capture_output=True, text=True)

    def stop(self, run: dict) -> None:
        sh("systemctl", "stop", "--no-block", unit(run))

    def look(self, run: dict) -> tuple[bool, int, str]:
        """Is it still there, and if not, how did it end?"""
        out = sh("systemctl", "show", unit(run), "-p", "ActiveState,SubState,ExecMainStatus,Result,LoadState")
        d = dict(line.split("=", 1) for line in out.splitlines() if "=" in line)
        there = d.get("ActiveState") in ("active", "activating", "deactivating", "reloading") and d.get("SubState") != "exited"
        result = d.get("Result", "") if d.get("LoadState") == "loaded" else "gone"
        if not there and d.get("LoadState") == "loaded":
            sh("systemctl", "stop" if d.get("SubState") == "exited" else "reset-failed", unit(run))
        return there, int(d.get("ExecMainStatus") or 0), result

    def hand_over(self, run: dict) -> None:
        """What it made is Cosmo's now, and what it said is in the folder as output.txt."""
        folder = FOLDER / run["run"]
        if folder.is_symlink() or not folder.is_dir():
            return
        sh("chown", "-hR", "-P", f"{OWNER}:{OWNER}", "--", str(folder))
        # Nothing of the run is alive any more, but it may have left a link here to be written through.
        at = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            try:
                os.unlink("output.txt", dir_fd=at)
            except FileNotFoundError:
                pass
            except OSError:
                return  # a folder of that name: his
            fd = os.open("output.txt", os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o660, dir_fd=at)
            with os.fdopen(fd, "wb") as out, open(STATE / f"{run['id']}.log", "rb") as log:
                while chunk := log.read(1 << 20):
                    out.write(chunk)
                os.fchmod(out.fileno(), 0o660)
            sh("chown", "-h", f"{OWNER}:{OWNER}", "--", str(folder / "output.txt"))
        finally:
            os.close(at)

    def vram_free(self) -> bool:
        used = sh("nvidia-smi", "--query-gpu=memory.used", "--format=csv,noheader,nounits")
        return used.isdigit() and int(used) < 2000

    def command(self, name: str) -> None:
        for cmd in COMMANDS[name]:
            subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


class Runs:
    def __init__(self, machine: Machine, now=time.time):
        self.m, self.now = machine, now
        old = read(STATE / "state.json")
        self.runs: list[dict] = [r for r in old.get("runs", []) if isinstance(r, dict) and ID.fullmatch(str(r.get("id")))]
        self.every: dict[str, dict] = old.get("every", {})
        self.saved = ""
        self.cleared_since = 0.0

    # ---- what is asked ----

    def take(self) -> None:
        for path in sorted(ASK.glob("*.json")):
            try:
                ask = read(path) if path.is_file() and not path.is_symlink() and path.stat().st_size < 10_000 else {}
            finally:
                path.unlink(missing_ok=True)
            try:
                self.do(ask)
            except (ValueError, KeyError, TypeError) as err:
                print(f"refused: {err}", flush=True)

    def do(self, ask: dict) -> None:
        what = ask.get("do")
        if what == "command":
            if ask.get("name") not in COMMANDS:
                raise ValueError("no such command")
            print(f"command: {ask['name']}", flush=True)
            return self.m.command(ask["name"])
        if what == "forget":
            self.every.pop(str(ask.get("run")), None)
            return
        if what == "start":
            _, _, sha = script_of(ask.get("run"))
            if sha != ask.get("sha256"):
                raise ValueError("that's not the script he was shown")
            if any(r["run"] == ask["run"] and r["state"] in OPEN for r in self.runs):
                raise ValueError("it's going already")
            how = {"run": ask["run"], "sha256": sha, "gpu": ask.get("gpu") is True, "steps_aside": ask.get("steps_aside") is not False}
            if ask.get("every") in EVERY:
                self.every[ask["run"]] = {**how, "every": ask["every"], "last": int(self.now())}
            else:
                self.every.pop(ask["run"], None)
            return self.add(how)
        run = next((r for r in self.runs if r["id"] == ask.get("id") and r["state"] in OPEN), None)
        if not run:
            raise ValueError("no such run")
        if what == "stop":
            run["then"] = "stopped"
            if run["state"] == "running":
                self.m.stop(run)
                run["stopping"] = self.now()
            else:
                self.end(run, "stopped")
        elif what == "pause" and run["state"] in ("running", "waiting", "aside"):
            self.aside(run, "paused", "Paused")
        elif what == "go_on" and run["state"] == "paused":
            run.update(state="waiting", why="")
        else:
            raise ValueError("can't do that now")

    def add(self, how: dict) -> None:
        run = {"id": f"{int(self.now()):x}{secrets.token_hex(3)}", **how, "state": "waiting", "why": "", "asked": int(self.now()), "started": 0, "ended": 0, "starts": 0, "exit": None}
        self.runs.insert(0, run)

    # ---- what goes on ----

    def aside(self, run: dict, state: str, why: str) -> None:
        if run["state"] == "running":
            run.update(then=state, why=why, stopping=self.now())
            self.m.stop(run)
        else:
            run.update(state=state, why=why)

    def end(self, run: dict, state: str, why: str = "") -> None:
        run.update(state=state, why=why, ended=int(self.now()))
        run.pop("then", None)
        run.pop("stopping", None)
        if run["starts"]:
            self.m.hand_over(run)
        print(f"{run['run']}: {state} {why}".strip(), flush=True)

    def follow(self) -> None:
        for run in [r for r in self.runs if r["state"] == "running"]:
            there, status, result = self.m.look(run)
            if there:
                self.trim(run)
                continue
            then = run.pop("then", None)
            run.pop("stopping", None)
            if then in ("aside", "paused"):
                run["state"] = then
            elif then == "stopped":
                self.end(run, "stopped")
            elif result == "gone" and run["steps_aside"]:
                run.update(state="waiting", why="The rig restarted")
            elif result == "gone":
                self.end(run, "failed", "The rig restarted")
            elif result == "success":
                run["exit"] = status
                self.end(run, "done")
            else:
                run["exit"] = status
                self.end(run, "failed", {"oom-kill": "It ran out of memory", "timeout": "It took longer than a week"}.get(result, f"It ended with code {status}"))

    def trim(self, run: dict) -> None:
        log = STATE / f"{run['id']}.log"
        try:
            if log.stat().st_size > LOG_MAX:
                with open(log, "r+b") as f:  # it writes at the end, wherever that is
                    f.seek(-LOG_KEEP, os.SEEK_END)
                    rest = f.read()
                    f.seek(0)
                    f.write(b"[the beginning was cut off]\n" + rest)
                    f.truncate()
        except OSError:
            pass

    def schedule(self) -> None:
        now = self.now()
        for name, how in list(self.every.items()):
            if now - how["last"] < EVERY[how["every"]] or any(r["run"] == name and r["state"] in OPEN for r in self.runs):
                continue
            how["last"] = int(now)
            try:
                same = script_of(name)[2] == how["sha256"]
            except ValueError:
                same = False
            how["changed"] = not same
            if same:
                self.add({k: how[k] for k in ("run", "sha256", "gpu", "steps_aside")})

    def begin(self) -> None:
        game, wanted = (GPU / "game").exists(), fresh(ASK / "wanted", WANTED_S)
        for run in [r for r in self.runs if r["gpu"] and r["state"] == "running" and "then" not in r]:
            if game:
                self.aside(run, "aside", "A game has the GPU")
            elif wanted and run["steps_aside"]:
                self.aside(run, "aside", "Something you asked for has the GPU")
        for run in [r for r in self.runs if r["state"] == "aside"]:
            if not game and not wanted:
                run.update(state="waiting", why="")

        going = [r for r in self.runs if r["state"] == "running"]
        waiting = [r for r in reversed(self.runs) if r["state"] == "waiting"]
        for run in [r for r in waiting if not r["gpu"]]:
            if len(going) < AT_ONCE:
                self.start(run)
                going.append(run)

        on = next((r for r in going if r["gpu"]), None)
        nxt = on or next((r for r in waiting if r["gpu"]), None)
        if not nxt or (not on and (game or (wanted and nxt["steps_aside"]))):
            if nxt:
                nxt["why"] = "Waits for a game" if game else "Waits for something you asked for"
            return self.give_back()
        mine = self.hold(nxt)
        if on:
            return
        if not mine:
            nxt["why"] = "Waits for a reservation of the GPU"
            return
        # Local AI and a job let go of the card within seconds.
        self.cleared_since = self.cleared_since or self.now()
        if (GPU / "held").exists() and (self.m.vram_free() or self.now() - self.cleared_since > 60):
            self.cleared_since = 0.0
            self.start(nxt)
        else:
            nxt["why"] = "Waits for the GPU to be free"

    def start(self, run: dict) -> None:
        try:
            self.m.start(run)
        except (ValueError, OSError, subprocess.SubprocessError) as err:
            said = getattr(err, "stderr", "") or str(err)
            return self.end(run, "failed", f"It couldn't start: {said.strip()[:200]}")
        run.update(state="running", why="", started=run["started"] or int(self.now()), starts=run["starts"] + 1)
        print(f"{run['run']}: started", flush=True)

    # The GPU is held like a reservation (rig_gpu.py), one that says whose it is.

    def hold(self, run: dict) -> bool:
        path = GPU / "ask/reserve.json"
        there = read(path)
        if there and there.get("run") != run["id"]:
            if there.get("run") is None:
                return False  # his own reservation, or `gpu run`
        until = int(self.now() * 1000) + 12 * 3600_000
        if there.get("run") != run["id"] or there.get("until", 0) < until - 3600_000:
            tmp = path.with_name(f"reserve.json.{os.getpid()}")
            tmp.write_text(json.dumps({"until": until, "why": run["run"], "since": int(self.now() * 1000), "run": run["id"]}))
            tmp.chmod(0o664)
            tmp.replace(path)
        return True

    def give_back(self) -> None:
        self.cleared_since = 0.0
        path = GPU / "ask/reserve.json"
        if read(path).get("run") is not None:
            path.unlink(missing_ok=True)

    def save(self) -> None:
        over = [r for r in self.runs if r["state"] not in OPEN]
        for run in over[KEEP:]:
            self.runs.remove(run)
            (STATE / f"{run['id']}.log").unlink(missing_ok=True)
        text = json.dumps({"runs": self.runs, "every": self.every})
        if text != self.saved:
            tmp = STATE / "state.json.tmp"
            tmp.write_text(text)
            tmp.chmod(0o640)
            tmp.replace(STATE / "state.json")
            self.saved = text

    def step(self) -> None:
        self.take()
        self.follow()
        self.schedule()
        self.begin()
        self.save()


def main() -> None:
    runs = Runs(Machine())
    while True:
        runs.step()
        time.sleep(1)


if __name__ == "__main__":
    main()
