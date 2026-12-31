"""python3 -m unittest test_rig (in this folder)"""

import unittest

from rig import pill, troubles, up_for, vpn_line

FINE = {
    "health": {"cpu_c": 70, "gpu_c": 40, "gpu_w": 23, "load": 2.0, "up_s": 90061, "failed": [], "disks": [["games", 92]]},
    "vpn": {"ready": True, "mode": "all", "server": "us-chi-wg-001", "answered": 30},
}


def but(part, **new):
    return FINE | {part: FINE[part] | new}


class Pill(unittest.TestCase):
    def test_quiet_when_all_is_well(self):
        self.assertEqual((pill(FINE)["text"], pill(FINE)["class"]), ("󰒋", "online"))

    def test_offline(self):
        self.assertEqual(pill(None)["class"], "offline")

    def test_troubles(self):
        self.assertEqual(troubles(but("health", failed=["magic.service"])), ["magic.service failed"])
        self.assertEqual(troubles(but("health", cpu_c=91)), ["CPU 91 °C"])
        self.assertEqual(troubles(but("vpn", answered=None)), ["VPN: no handshake"])
        self.assertEqual(troubles(but("vpn", mode="off", answered=None)), [])
        self.assertEqual(troubles({**FINE, "vpn": {}}), [])

    def test_words(self):
        self.assertEqual(up_for(90061), "1d 1h")
        self.assertEqual(vpn_line({"ready": False}), "not enrolled")


if __name__ == "__main__":
    unittest.main()
