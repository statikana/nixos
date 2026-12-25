"""python3 -m unittest modules/rig/gpu/rig_gpu_test.py"""

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).parent))
import rig_gpu as g

HOUR = 3600 * 1000


class Files(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        d = Path(tmp.name)
        (d / "ask").mkdir()
        for name, path in {"HELD": d / "held", "GAME": d / "game", "ASK": d / "ask/reserve.json", "TURN": d / "ask/turn"}.items():
            p = mock.patch.object(g, name, path)
            p.start()
            self.addCleanup(p.stop)
        self.dir, self.now, self.did = d, g.now_ms(), []

    def settle(self, held, game=False, after=0):
        return g.settle(held, game, self.now + after, self.did.append)


class Reservations(Files):
    def test_a_while_of_your_own(self):
        g.reserve(3 * HOUR, "training")
        held = self.settle(None)
        self.assertEqual((held["by"], held["why"], self.did), ("reservation", "training", ["stop"]))
        self.assertEqual(json.loads(g.HELD.read_text()), held)
        self.assertEqual(self.settle(held, after=2 * HOUR), held)
        self.assertIsNone(self.settle(held, after=4 * HOUR))
        self.assertEqual(self.did, ["stop", "start"])
        self.assertFalse(g.HELD.exists() or g.ASK.exists())

    def test_given_back_early(self):
        g.reserve(HOUR, "")
        held = self.settle(None)
        g.ASK.unlink()
        self.assertIsNone(self.settle(held))
        self.assertEqual(self.did, ["stop", "start"])

    def test_nothing_in_the_file_is_trusted(self):
        for bad in ("", "[]", '"x"', "{}", '{"until": "soon"}', '{"until": 1}', '{"pid": 1, "born": 0}', '{"pid": -1}', '{"until": NaN}', '{"until": 1e300}'):
            g.ASK.write_text(bad)
            self.assertIsNone(self.settle(None), bad)
        self.assertEqual(self.did, [])
        g.ASK.write_text(json.dumps({"until": self.now + 9e11, "why": "x\n<b>" + "y" * 500, "since": self.now + HOUR}))
        held = self.settle(None)
        self.assertLessEqual(held["until"], self.now + g.DAY + 5000)
        self.assertRegex(held["why"], r"^xby{78}$")
        self.assertLessEqual(held["since"], self.now)
        self.assertEqual(self.settle(held, after=1000), held)  # the same from one look to the next

    def test_a_program_has_it_until_it_ends(self):
        g.reserve(5 * HOUR, "all evening")
        child = subprocess.Popen(["sleep", "30"])
        g.write(g.ASK, {"pid": child.pid, "born": g.born(child.pid), "why": "self-play", "since": self.now, "then": g.read(g.ASK)})
        held = self.settle(None)
        self.assertEqual((held["why"], held["until"]), ("self-play", None))
        child.kill()
        child.wait()
        held = self.settle(held)
        self.assertEqual(held["why"], "all evening")  # back to the reservation it ran inside of
        self.assertEqual(self.did, ["stop"])  # and Ollama stayed off throughout


class Games(Files):
    def test_a_game_comes_first(self):
        g.reserve(HOUR, "training")
        held = self.settle(self.settle(None), game=True)
        self.assertEqual(held["by"], "game")
        self.assertEqual(self.settle(held, game=True, after=5000), held)
        self.assertEqual(self.settle(held)["why"], "training")
        self.assertEqual(self.did, ["stop"])

    def test_a_stream_that_reconnects_is_the_same_one(self):
        sessions = 1
        with mock.patch.object(g, "smi", lambda *_: [[str(sessions)]]), mock.patch.object(g.time, "monotonic", lambda: self.t):
            self.t = 1000.0
            s = g.Stream()
            self.assertTrue(s.look() and g.GAME.exists())
            sessions, self.t = 0, 1020.0
            self.assertTrue(s.look())
            sessions, self.t = 1, 1040.0
            self.assertTrue(s.look())
            sessions, self.t = 0, 1071.0
            self.assertFalse(s.look() or g.GAME.exists())


class Command(Files):
    def test_durations(self):
        self.assertEqual([g.duration(t) // 60_000 for t in ("3h", "90m", "1h30m", "1.5h", "99h")], [180, 90, 90, 90, 1440])
        for bad in ("", "3", "h", "3 days"):
            with self.assertRaises(Exception):
                g.duration(bad)

    def test_run_takes_turns_and_gives_the_exit_code(self):
        env = {**os.environ, "RIG_GPU_DIR": str(self.dir)}
        g.HELD.write_text("{}")  # the guard's part
        me = str(Path(g.__file__))
        fake = self.dir / "bin"
        fake.mkdir()
        (fake / "nvidia-smi").write_text("#!/bin/sh\necho 300\n")
        (fake / "nvidia-smi").chmod(0o755)
        env["PATH"] = f"{fake}:{env['PATH']}"
        t = time.monotonic()
        one = subprocess.Popen([sys.executable, me, "run", "-w", "first", "sh", "-c", "sleep 1; exit 7"], env=env)
        while not g.ASK.exists():
            time.sleep(0.02)
        self.assertEqual(g.read(g.ASK)["why"], "first")
        two = subprocess.run([sys.executable, me, "run", "--", "sh", "-c", "exit 0"], env=env, capture_output=True, text=True)
        self.assertIn("another `gpu run` has it", two.stderr)
        self.assertGreater(time.monotonic() - t, 1)
        self.assertEqual((one.wait(), two.returncode), (7, 0))


if __name__ == "__main__":
    unittest.main()
