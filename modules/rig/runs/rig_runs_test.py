"""python3 -m unittest modules/rig/runs/rig_runs_test.py"""

import hashlib
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).parent))
import rig_runs as r


class Fake(r.Machine):
    def __init__(self):
        self.did, self.up, self.free = [], {}, True

    def start(self, run):
        if r.script_of(run["run"])[2] != run["sha256"]:
            raise ValueError("the script changed since it was started")
        self.did.append(f"start {run['run']}")
        self.up[run["id"]] = True

    def stop(self, run):
        self.did.append(f"stop {run['run']}")
        self.up[run["id"]] = (False, 0, "success")

    def look(self, run):
        is_up = self.up.get(run["id"], (False, 0, "gone"))
        return (True, 0, "") if is_up is True else is_up

    def hand_over(self, run):
        self.did.append(f"hand over {run['run']}")

    def vram_free(self):
        return self.free

    def command(self, name):
        self.did.append(f"command {name}")


class Runs(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        d = Path(tmp.name)
        for name in ("folder", "state", "ask", "gpu/ask"):
            (d / name).mkdir(parents=True)
        for name, path in {"FOLDER": d / "folder", "STATE": d / "state", "ASK": d / "ask", "GPU": d / "gpu"}.items():
            p = mock.patch.object(r, name, path)
            p.start()
            self.addCleanup(p.stop)
        self.d, self.t, self.m = d, 1_800_000_000.0, Fake()
        self.runs = r.Runs(self.m, lambda: self.t)
        for name in ("Train", "Tidy"):
            self.script(name, "echo hi")

    def script(self, name, text):
        (self.d / "folder" / name).mkdir(exist_ok=True)
        (self.d / "folder" / name / "run.sh").write_text(text)
        return hashlib.sha256(text.encode()).hexdigest()

    def ask(self, **ask):
        (self.d / "ask/x.json").write_text(json.dumps(ask))
        self.step()

    def step(self, n=1):
        for _ in range(n):
            self.runs.step()
            self.t += 1
            held, asked = self.d / "gpu/held", self.d / "gpu/ask/reserve.json"  # the guard
            held.touch() if asked.exists() or (self.d / "gpu/game").exists() else held.unlink(missing_ok=True)

    def start(self, name="Train", **how):
        self.ask(**{"do": "start", "run": name, "sha256": r.script_of(name)[2], "gpu": True, **how})
        self.step(2)
        return self.runs.runs[0]

    def test_a_run_from_start_to_end(self):
        run = self.start()
        self.assertEqual((run["state"], run["starts"], self.m.did), ("running", 1, ["start Train"]))
        self.assertEqual(json.loads((self.d / "gpu/ask/reserve.json").read_text())["why"], "Train")
        self.m.up[run["id"]] = (False, 0, "success")
        self.step()
        self.assertEqual((run["state"], run["exit"]), ("done", 0))
        self.assertFalse((self.d / "gpu/ask/reserve.json").exists())
        self.assertEqual(json.loads((self.d / "state/state.json").read_text())["runs"][0]["state"], "done")

    def test_one_that_fails_says_how(self):
        for result, code, why in [("exit-code", 3, "code 3"), ("oom-kill", 9, "memory")]:
            run = self.start()
            self.m.up[run["id"]] = (False, code, result)
            self.step()
            self.assertEqual(run["state"], "failed")
            self.assertIn(why, run["why"])

    def test_a_game_comes_first_whatever_was_agreed(self):
        run = self.start(steps_aside=False)
        (self.d / "gpu/game").touch()
        self.step(2)
        self.assertEqual((run["state"], run["why"]), ("aside", "A game has the GPU"))
        self.assertFalse((self.d / "gpu/ask/reserve.json").exists())
        self.step(5)
        self.assertEqual(self.m.did, ["start Train", "stop Train"])
        (self.d / "gpu/game").unlink()
        self.step(4)
        self.assertEqual((run["state"], run["starts"]), ("running", 2))

    def test_what_he_asks_for_by_hand_comes_first_if_agreed(self):
        for agreed, state in [(True, "aside"), (False, "running")]:
            run = self.start(steps_aside=agreed)
            (self.d / "ask/wanted").touch()
            self.step(3)
            self.assertEqual(run["state"], state)
            (self.d / "ask/wanted").unlink()
            self.step(4)
            self.assertEqual(run["state"], "running")
            self.ask(do="stop", id=run["id"])
            self.step()
            self.assertEqual(run["state"], "stopped")

    def test_it_waits_for_his_own_reservation_and_for_the_card(self):
        mine = self.d / "gpu/ask/reserve.json"
        mine.write_text('{"until": 9e15, "why": "evening"}')
        run = self.start()
        self.assertEqual((run["state"], run["why"]), ("waiting", "Waits for a reservation of the GPU"))
        self.assertEqual(json.loads(mine.read_text())["why"], "evening")
        mine.unlink()
        self.m.free = False
        self.step(5)
        self.assertEqual((run["state"], run["why"]), ("waiting", "Waits for the GPU to be free"))
        self.m.free = True
        self.step()
        self.assertEqual(run["state"], "running")

    def test_only_one_has_the_gpu(self):
        first, second = self.start("Train"), self.start("Tidy")
        self.assertEqual((first["state"], second["state"]), ("running", "waiting"))
        self.ask(do="stop", id=first["id"])
        self.step(4)
        self.assertEqual((first["state"], second["state"]), ("stopped", "running"))

    def test_pause_and_go_on(self):
        run = self.start()
        self.ask(do="pause", id=run["id"])
        self.step(3)
        self.assertEqual(run["state"], "paused")
        self.assertFalse((self.d / "gpu/ask/reserve.json").exists())
        self.ask(do="go_on", id=run["id"])
        self.step(3)
        self.assertEqual((run["state"], run["starts"]), ("running", 2))

    def test_nothing_that_is_asked_is_trusted(self):
        sha = r.script_of("Train")[2]
        (self.d / "folder/link").symlink_to(self.d / "folder/Train")
        (self.d / "folder/empty").mkdir()
        (self.d / "folder/sly").mkdir()
        (self.d / "folder/sly/run.sh").symlink_to("/etc/hostname")
        for name in ("..", ".", "", "/etc", "../folder/Train", "Train/", "link", "empty", "sly", "nope", "-x", "a\nb", 'x" /etc:/y', None, 7, ["Train"]):
            self.ask(do="start", run=name, sha256=sha)
        self.ask(do="start", run="Train", sha256="0" * 64)
        self.ask(do="command", name="rm")
        self.ask(do="command", name=["reboot"])
        self.ask(do="stop", id="nope")
        self.ask(do="what")
        for bad in ("", "[]", "{", "null"):
            (self.d / "ask/x.json").write_text(bad)
            self.step()
        (self.d / "ask/x.json").symlink_to("/etc/hostname")
        self.step()
        self.assertEqual((self.runs.runs, self.m.did, list((self.d / "ask").iterdir())), ([], [], []))
        self.ask(do="command", name="restart-magic")
        self.assertEqual(self.m.did, ["command restart-magic"])

    def test_a_script_that_changed_in_between_does_not_start(self):
        self.m.free = False
        run = self.start()
        self.script("Train", "echo something else")
        self.m.free = True
        self.step(2)
        self.assertEqual(run["state"], "failed")
        self.assertIn("changed", run["why"])

    def test_every_day_until_it_changes(self):
        run = self.start("Tidy", gpu=False, every="day")
        self.m.up[run["id"]] = (False, 0, "success")
        self.step()
        self.t += 86400
        self.step(2)
        again = self.runs.runs[0]
        self.assertEqual((again["run"], again["state"], len(self.runs.runs)), ("Tidy", "running", 2))
        self.m.up[again["id"]] = (False, 0, "success")
        self.script("Tidy", "echo new")
        self.t += 86400
        self.step(2)
        self.assertEqual((len(self.runs.runs), self.runs.every["Tidy"]["changed"]), (2, True))
        self.ask(do="forget", run="Tidy")
        self.assertEqual(self.runs.every, {})

    def test_after_a_restart_it_starts_again_if_it_may(self):
        a = self.start(steps_aside=True)
        self.m.up.clear()
        self.runs = r.Runs(self.m, lambda: self.t)
        self.step(3)
        self.assertEqual((self.runs.runs[0]["state"], self.runs.runs[0]["starts"]), ("running", 2))
        self.assertEqual(self.runs.runs[0]["id"], a["id"])

    def test_a_long_output_loses_its_beginning(self):
        run = self.start()
        log = self.d / f"state/{run['id']}.log"
        with mock.patch.object(r, "LOG_MAX", 100), mock.patch.object(r, "LOG_KEEP", 10):
            log.write_bytes(b"a" * 200 + b"the end...")
            self.step()
        self.assertEqual(log.read_bytes(), b"[the beginning was cut off]\nthe end...")


if __name__ == "__main__":
    unittest.main()
