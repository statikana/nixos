"""python3 -m unittest modules/rig/site/peckhamr_deploy_test.py"""

import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import sys

sys.path.insert(0, str(Path(__file__).parent))
import peckhamr_deploy as d

A, B = "a" * 40, "b" * 40


def flow(name, status="completed", conclusion="success", n=1, attempt=1):
    return {"name": name, "status": status, "conclusion": conclusion, "run_number": n, "run_attempt": attempt}


class Rules(unittest.TestCase):
    def test_ci(self):
        self.assertEqual(d.judge([])[0], "waiting")
        self.assertEqual(d.judge([flow("Magic engine")])[0], "waiting")  # CI itself hasn't shown up yet
        self.assertEqual(d.judge([flow("CI"), flow("Magic engine", "in_progress", None)]), ("waiting", "Magic engine"))
        self.assertEqual(d.judge([flow("CI"), flow("Magic engine", conclusion="failure")]), ("failed", "Magic engine"))
        self.assertEqual(d.judge([flow("CI", conclusion="cancelled")])[0], "failed")
        self.assertEqual(d.judge([flow("CI", conclusion="failure"), flow("CI", attempt=2)])[0], "passed")

    def test_migrations(self):
        for sql in ["CREATE TABLE a (x INT);", "ALTER TABLE a ADD COLUMN y INT; -- replaces the old DROP", "INSERT OR IGNORE INTO a VALUES ('delete me');", "CREATE TABLE b (x REFERENCES a(x) ON DELETE CASCADE);"]:
            self.assertFalse(d.rewrites_data(sql), sql)
        for sql in ["drop table a;", "ALTER TABLE a RENAME TO b;", "ALTER TABLE a DROP COLUMN x;", "UPDATE a SET x = 1;", "/* tidy */ DELETE FROM a;", "INSERT OR REPLACE INTO a SELECT 1;"]:
            self.assertTrue(d.rewrites_data(sql), sql)

    def test_site_history(self):
        root = Path.home() / "statikana/peckhamr.com/migrations"
        if not root.exists():
            self.skipTest("no site repo here")
        risky = {str(p.relative_to(root)) for p in root.glob("*/*.sql") if d.rewrites_data(p.read_text())}
        self.assertIn("drive/0009_drop_old_link_tables.sql", risky)
        self.assertNotIn("drive/0010_runner.sql", risky)


class Timer(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        for name, value in {"STATE_DIR": Path(tmp.name), "PROFILE": Path(tmp.name) / "profile", "STREAMING": Path(tmp.name) / "streaming"}.items():
            p = mock.patch.object(d, name, value)
            p.start()
            self.addCleanup(p.stop)
        self.dir = Path(tmp.name)
        self.live(A)
        self.done = []
        self.verdict = ("passed", "CI")
        for name, fn in {"newest": lambda: B, "ci": lambda sha: self.verdict, "build": lambda sha: self.package(sha), "switch": self.switch}.items():
            p = mock.patch.object(d, name, fn)
            p.start()
            self.addCleanup(p.stop)

    def package(self, sha, disks="same", **sql):
        root = self.dir / f"pkg-{sha[:3]}"
        (root / "lib/peckhamr/build").mkdir(parents=True, exist_ok=True)
        (root / "lib/peckhamr/migrations/drive").mkdir(parents=True, exist_ok=True)
        (root / "lib/peckhamr/build/rig-files.mjs").write_text(self.disks if sha == B and hasattr(self, "disks") else disks)
        for name, text in (getattr(self, "sql", {}) if sha == B else {}).items():
            (root / "lib/peckhamr/migrations/drive" / name).write_text(text)
        (root / "rev").write_text(sha)
        return root

    def live(self, sha):
        d.PROFILE.unlink(missing_ok=True)
        d.PROFILE.symlink_to(self.package(sha))

    def switch(self, package, sha):
        self.done.append(sha)
        self.live(sha)

    def look(self):
        with mock.patch("sys.argv", ["peckhamr-deploy"]):
            d.main()
        return json.loads((self.dir / "state.json").read_text())

    def test_goes_live_once_tests_pass(self):
        self.verdict = ("waiting", "CI")
        self.assertEqual(self.look()["status"], "waiting")
        self.assertEqual(self.done, [])
        self.verdict = ("passed", "CI")
        self.assertEqual(self.look()["status"], "live")
        self.look()
        self.assertEqual(self.done, [B])

    def test_failed_tests_change_nothing_until_they_pass(self):
        self.verdict = ("failed", "CI")
        self.assertEqual((self.look()["status"], self.done), ("ci_failed", []))
        self.verdict = ("passed", "CI")
        self.assertEqual(self.look()["status"], "live")

    def test_waits_while_a_game_streams(self):
        d.STREAMING.touch()
        with self.assertRaises(FileNotFoundError):
            self.look()
        self.assertEqual(self.done, [])

    def test_holds_risky_versions_until_approved(self):
        self.sql = {"0012_tidy.sql": "DROP TABLE old;"}
        state = self.look()
        self.assertEqual((state["status"], state["live"], self.done), ("held", A, []))
        self.assertIn("0012_tidy.sql", state["message"])
        self.look()
        self.assertEqual(self.done, [])
        with mock.patch("sys.argv", ["peckhamr-deploy", "now", B, "--approve"]):
            d.main()
        self.assertEqual(self.done, [B])

    def test_holds_changes_to_the_disk_reader(self):
        self.disks = "changed"
        self.assertIn("disks", self.look()["message"])

    def test_a_version_that_failed_is_not_tried_again(self):
        def broken(package, sha):
            self.done.append(sha)
            raise d.Stop("failed", "It didn't start.")

        with mock.patch.object(d, "switch", broken):
            self.assertEqual(self.look()["status"], "failed")
            self.look()
        self.assertEqual(self.done, [B])


if __name__ == "__main__":
    unittest.main()
