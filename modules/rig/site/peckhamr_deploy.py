"""Puts new versions of peckhamr.com live (modules/rig/site/deploy.nix).

    peckhamr-deploy                  one look, run by a timer: is there a newer master that passed CI?
    peckhamr-deploy now [COMMIT]     deploy it and watch; what `npm run deploy` in the site repo runs
        --skip-ci                    don't wait for GitHub's tests
        --approve                    go ahead with a version that was held
    peckhamr-deploy rollback         back to the version before; stays there until the next push
    peckhamr-deploy status

The rig asks GitHub; nothing outside can reach in or holds a key to it. The version that's live is
the Nix profile /nix/var/nix/profiles/peckhamr. A version that doesn't answer after the switch is
swapped back. Two kinds of change are held until someone says --approve: migrations that delete or
rewrite data, and changes to the program that reads the rig's disks (build/rig-files.mjs).

What happened last is in state.json, which rig-status passes on to /status and the phone alerts.
"""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

REPO = os.environ.get("DEPLOY_REPO", "statikana/peckhamr.com")
BRANCH = "master"
PROFILE = Path(os.environ.get("DEPLOY_PROFILE", "/nix/var/nix/profiles/peckhamr"))
STATE_DIR = Path(os.environ.get("DEPLOY_STATE", "/var/lib/peckhamr-deploy"))
BUILD_EXPR = os.environ.get("DEPLOY_EXPR", "")
DATABASES = Path("/var/lib/peckhamr/db")
STREAMING = Path("/run/rig-gpu/game")
SITE = "http://127.0.0.1:3000"  # through the front door, like everyone (front-door.nix)
UNITS = ["rig-files.service", "peckhamr.service", "peckhamr-public.service"]
KEEP_COPIES = 3
# Decided for this commit: the timer leaves it alone until there's a newer one.
SETTLED = {"failed", "held", "rolled_back"}

REWRITES = re.compile(r"\b(DROP|DELETE|UPDATE|RENAME|TRUNCATE|REPLACE\s+INTO|INSERT\s+OR\s+REPLACE)\b", re.I)


class Stop(Exception):
    """Ends the deploy with a state and a message for people."""

    def __init__(self, status: str, message: str):
        super().__init__(message)
        self.status = status


def say(text: str) -> None:
    print(f"deploy: {text}", flush=True)


def run(*cmd: str, check: bool = True) -> str:
    return subprocess.run(cmd, check=check, stdout=subprocess.PIPE, text=True).stdout.strip()


def read_state() -> dict:
    try:
        return json.loads((STATE_DIR / "state.json").read_text())
    except (OSError, ValueError):
        return {}


def write_state(status: str, sha: str, message: str = "") -> None:
    old = read_state()
    new = {"status": status, "sha": sha, "live": live_sha(), "message": message}
    if {k: old.get(k) for k in new} == new:
        return
    tmp = STATE_DIR / "state.json.tmp"
    tmp.write_text(json.dumps({**new, "at": int(time.time() * 1000)}))
    tmp.chmod(0o644)
    tmp.replace(STATE_DIR / "state.json")


def live_sha() -> str:
    try:
        return (PROFILE / "rev").read_text().strip()
    except OSError:
        return ""


def newest() -> str:
    out = run("git", "ls-remote", f"https://github.com/{REPO}", f"refs/heads/{BRANCH}")
    sha = out.split()[0] if out else ""
    if not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise RuntimeError("GitHub didn't name the newest commit")
    return sha


def ci(sha: str) -> tuple[str, str]:
    """("passed" | "failed" | "waiting", names). Without a login: 60 questions an hour."""
    url = f"https://api.github.com/repos/{REPO}/actions/runs?head_sha={sha}&event=push&per_page=50"
    req = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json", "User-Agent": "deploy-check"})
    try:
        with urllib.request.urlopen(req, timeout=20) as res:
            runs = json.load(res)["workflow_runs"]
    except (OSError, ValueError, KeyError) as err:
        return "waiting", f"couldn't ask GitHub: {err}"
    return judge(runs)


def judge(runs: list[dict]) -> tuple[str, str]:
    # Newest run of each workflow: a failed one can be run again.
    last: dict[str, dict] = {}
    for r in sorted(runs, key=lambda r: (r["run_number"], r.get("run_attempt", 1))):
        last[r["name"]] = r
    bad = [n for n, r in last.items() if r["status"] == "completed" and r["conclusion"] not in ("success", "skipped", "neutral")]
    if bad:
        return "failed", ", ".join(sorted(bad))
    pending = [n for n, r in last.items() if r["status"] != "completed"]
    # Other workflows may be skipped for a commit, but "CI" always runs.
    if pending or "CI" not in last:
        return "waiting", ", ".join(sorted(pending)) or "CI"
    return "passed", ", ".join(sorted(last))


def build(sha: str) -> Path:
    expr = f'import {BUILD_EXPR} {{ rev = "{sha}"; }}'
    res = subprocess.run(["nix", "build", "--no-link", "--print-out-paths", "--impure", "--expr", expr], stdout=subprocess.PIPE, text=True)
    if res.returncode or not res.stdout.strip():
        raise Stop("failed", "It didn't build. The version before is still live.")
    return Path(res.stdout.strip())


def migrations(package: Path) -> dict[str, Path]:
    root = package / "lib/peckhamr/migrations"
    return {str(p.relative_to(root)): p for p in root.glob("*/*.sql")}


def new_migrations(old: Path, new: Path) -> dict[str, Path]:
    known = migrations(old)
    return {name: p for name, p in sorted(migrations(new).items()) if name not in known}


def rewrites_data(sql: str) -> bool:
    plain = re.sub(r"--[^\n]*|/\*.*?\*/", " ", sql, flags=re.S)
    plain = re.sub(r"'(?:[^']|'')*'", "''", plain)  # words inside text don't count
    plain = re.sub(r"\bON\s+(CONFLICT\b[^;]*?DO\s+UPDATE|(DELETE|UPDATE)\s+\w+)", " ", plain, flags=re.I)
    return bool(REWRITES.search(plain))


def reasons_to_hold(old: Path, new: Path) -> list[str]:
    why = []
    risky = [n for n, p in new_migrations(old, new).items() if rewrites_data(p.read_text())]
    if risky:
        why.append(f"deletes or rewrites stored data ({', '.join(risky)})")
    disks = "lib/peckhamr/build/rig-files.mjs"
    if (old / disks).read_bytes() != (new / disks).read_bytes():
        why.append("changes the program that reads the rig's disks")
    return why


def answers(path: str) -> bool:
    try:
        with urllib.request.urlopen(SITE + path, timeout=5) as res:
            body = res.read()
            return res.status == 200 and ("action=" not in path or json.loads(body).get("ok") is True)
    except (OSError, ValueError):
        return False


def pid(unit: str) -> str:
    return run("systemctl", "show", unit, "-p", "MainPID", "--value", check=False)


def healthy(seconds: int = 60) -> bool:
    """Do all programs run and does the site answer, and are they still the same ones a bit later?"""
    end = time.time() + seconds
    while time.time() < end:
        before = [pid(u) for u in UNITS]
        if "0" not in before and all(answers(p) for p in ("/", "/notes/", "/cosmo/api?action=device_status")):
            time.sleep(8)
            if [pid(u) for u in UNITS] == before and answers("/"):
                return True
        time.sleep(1)
    return False


def use(package: Path, before_start=None) -> None:
    run("systemctl", "stop", *UNITS)
    try:
        if before_start:
            before_start()
        run("nix-env", "-p", str(PROFILE), "--set", str(package))
    finally:
        # Clears "failed too often" from a version that kept crashing.
        run("systemctl", "reset-failed", *UNITS, check=False)
        run("systemctl", "start", *UNITS, check=False)


def copy_databases(sha: str) -> None:
    """The databases as they were before this version's migrations. The site is stopped."""
    root = STATE_DIR / "databases"
    root.mkdir(mode=0o700, exist_ok=True)
    dest = root / f"{time.strftime('%Y%m%d-%H%M%S')}-before-{sha[:7]}"
    run("cp", "-a", "--reflink=auto", str(DATABASES), str(dest))
    for old in sorted(root.iterdir())[:-KEEP_COPIES]:
        shutil.rmtree(old)


def switch(new: Path, sha: str) -> None:
    old = PROFILE.resolve() if PROFILE.exists() else None
    fresh = new_migrations(old, new) if old else {}
    say(f"switching to {sha[:7]}" + (f", with {len(fresh)} migration(s)" if fresh else ""))
    use(new, (lambda: copy_databases(sha)) if fresh else None)
    if healthy():
        return
    if not old:
        raise Stop("failed", "It didn't start, and there is no version before it.")
    say(f"{sha[:7]} doesn't answer; going back")
    use(old)
    raise Stop("failed", "It didn't start. " + ("The version before is live again." if healthy() else "The version before doesn't answer either!"))


def deploy(sha: str, approve: bool) -> None:
    write_state("building", sha)
    say(f"building {sha[:7]}")
    package = build(sha)
    if PROFILE.exists() and not approve:
        why = reasons_to_hold(PROFILE.resolve(), package)
        if why:
            raise Stop("held", f"It {' and '.join(why)}. To go ahead: DEPLOY_APPROVE=1 npm run deploy")
    switch(package, sha)
    write_state("live", sha)
    say(f"{sha[:7]} is live")


def look() -> None:
    """The timer's turn."""
    if STREAMING.exists():
        return  # a build would get in a game's way
    sha = newest()
    if sha == live_sha():
        return write_state("live", sha)
    state = read_state()
    if state.get("sha") == sha and state.get("status") in SETTLED:
        return
    verdict, names = ci(sha)
    if verdict == "passed":
        deploy(sha, approve=False)
    else:
        write_state("ci_failed" if verdict == "failed" else "waiting", sha, names)


def now(sha: str, skip_ci: bool, approve: bool) -> None:
    if sha == live_sha():
        write_state("live", sha)
        return say(f"{sha[:7]} is live already")
    if not skip_ci:
        say(f"waiting for GitHub's tests on {sha[:7]}")
        end = time.time() + 25 * 60
        while (verdict := ci(sha))[0] == "waiting":
            write_state("waiting", sha, verdict[1])
            if time.time() > end:
                sys.exit(f"deploy: still waiting for {verdict[1]} after 25 minutes; the rig keeps looking by itself")
            time.sleep(30)
        if verdict[0] == "failed":
            write_state("ci_failed", sha, verdict[1])
            sys.exit(f"deploy: the tests failed on {sha[:7]}: {verdict[1]}. Nothing changed.")
    deploy(sha, approve)


def rollback() -> None:
    gone = live_sha()
    run("systemctl", "stop", *UNITS)
    try:
        run("nix-env", "-p", str(PROFILE), "--rollback")
    finally:
        run("systemctl", "start", *UNITS, check=False)
    ok = healthy()
    write_state("rolled_back", newest(), f"Went back from {gone[:7]} by hand. The next push goes live again.")
    say(f"{live_sha()[:7] or 'the version before'} is {'live' if ok else 'NOT ANSWERING'}")


def main() -> None:
    p = argparse.ArgumentParser(prog="peckhamr-deploy")
    p.add_argument("what", nargs="?", choices=["now", "rollback", "status"])
    p.add_argument("commit", nargs="?", default="")
    p.add_argument("--skip-ci", action="store_true")
    p.add_argument("--approve", action="store_true")
    a = p.parse_args()
    if a.commit and not re.fullmatch(r"[0-9a-f]{40}", a.commit):
        p.error("the commit has to be a full hash")
    if a.what == "status":
        return print(json.dumps(read_state(), indent=2))

    STATE_DIR.mkdir(parents=True, exist_ok=True)
    with open(STATE_DIR / "lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | (0 if a.what else fcntl.LOCK_NB))
        except BlockingIOError:
            return
        if a.what == "rollback":
            return rollback()
        sha = a.commit
        try:
            if a.what == "now":
                sha = sha or newest()
                now(sha, a.skip_ci, a.approve)
            else:
                look()
        except Stop as err:
            sha = sha or read_state().get("sha", "")
            write_state(err.status, sha, str(err))
            say(f"{sha[:7]}: {err}")
            # For the timer this is an answer, not a crash: the site's alerts pass it on.
            if a.what:
                sys.exit(1)


if __name__ == "__main__":
    main()
