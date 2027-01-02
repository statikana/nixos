"""python3 -m unittest modules/rig/settings/rig_config_test.py (the VPN's own test is _vpn-test.nix)"""

import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).parent))
os.environ["RIG_CONFIG_STATE"] = tempfile.mkdtemp()
import rig_config as c  # noqa: E402
import rig_vpn as v  # noqa: E402


class Settings(unittest.TestCase):
    def setUp(self):
        self.ran = []
        patch = mock.patch.object(c, "sh", lambda *cmd, check=False: self.ran.append(cmd) or "")
        patch.start()
        self.addCleanup(patch.stop)

    def test_only_what_is_offered(self):
        for name, value in (("gpu-watts", "600"), ("torrents", "maybe"), ("nope", "on")):
            with self.assertRaises(SystemExit):
                c.put(name, value)
        self.assertEqual(self.ran, [])

    def test_whats_set_is_put_back(self):
        c.put("gpu-watts", "350")
        self.assertEqual(json.loads(c.SETTINGS.read_text())["gpu-watts"], "350")
        self.ran.clear()
        c.put_back()
        self.assertIn(("nvidia-smi", "-pl", "350"), self.ran)

    def test_a_service_stays_off(self):
        c.put("torrents", "off")
        self.assertEqual(c.BY_NAME["torrents"].get(), "off")
        self.assertTrue((c.OFF / "qbittorrent").exists())
        self.assertNotIn("torrents", c.read_json(c.SETTINGS))
        c.put("torrents", "on")
        self.assertEqual(c.BY_NAME["torrents"].get(), "on")

    def test_every_service_that_can_be_off_asks_first(self):
        """default.nix gives each unit the condition that makes `off` last."""
        nix = (Path(__file__).parent / "default.nix").read_text()
        for s in c.SETTINGS_THERE_ARE:
            if isinstance(s, c.Service):
                self.assertIn(f'"{s.unit}"', nix)


class Rules(unittest.TestCase):
    def test_what_goes_around_comes_before_what_goes_in(self):
        rules = v.rules("all", False, [10, 11], [20], [])
        inside = next(r["priority"] for r in rules if r["table"] == "5151")
        self.assertTrue(all(r["priority"] < inside for r in rules if r["table"] == "main"))
        self.assertTrue(all(5270 < r["priority"] < 5400 for r in rules))

    def test_exit_node_traffic_goes_in_with_the_torrents_only_if_it_should(self):
        ins = lambda exit_node: [r for r in v.rules("torrents", exit_node, [10], [20, 21], ["1.1.1.1"]) if r["table"] == "5151"]
        self.assertEqual([r.get("uid_start") for r in ins(False)], [20, 21])
        self.assertEqual([r.get("dst") or r.get("iif") or r["uid_start"] for r in ins(True)], ["1.1.1.1", 20, 21, "tailscale0"])

    def test_off(self):
        self.assertEqual(v.rules("off", True, [10], [20], ["1.1.1.1"]), [])


if __name__ == "__main__":
    unittest.main()
