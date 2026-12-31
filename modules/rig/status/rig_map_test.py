"""python3 modules/rig/status/rig_map_test.py"""

import unittest

import rig_map as m

DECLARED = {
    "modules": {"site": ["modules/rig/site/website.nix"], "backup": ["modules/rig/x.nix"]},
    "walls": {"web": [8787]},
    "root_only": [3001],
    "open_at_home": {"tcp": [22], "udp": []},
    "users": {"web": {"files": [], "what": "", "key": False, "groups": ["web"]}},
    "versions": {"nixos": "26.11", "nvidia": "1"},
}
SS = """\
LISTEN 0 511 127.0.0.1:3001 0.0.0.0:* users:(("node",pid=10,fd=3))
LISTEN 0 511 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=11,fd=3))
LISTEN 0 511 [::1]:22 [::]:* users:(("sshd",pid=11,fd=4))
LISTEN 0 511 *:11434 *:* users:(("ollama",pid=12,fd=4))
LISTEN 0 511 127.0.0.1:41257 0.0.0.0:* users:(("runner",pid=12,fd=5))
LISTEN 0 511 100.101.1.2%tailscale0:443 0.0.0.0:* users:(("tailscaled",pid=13,fd=4))
LISTEN 0 511 127.0.0.1:41000 0.0.0.0:* users:(("claude",pid=14,fd=4))
LISTEN 0 511 0.0.0.0:47984 0.0.0.0:* users:(("sunshine",pid=15,fd=4))
"""
CGROUPS = {
    "10": "0::/system.slice/site.service",
    "11": "0::/system.slice/sshd.service",
    "12": "0::/system.slice/ollama.service/inner",
    "13": "0::/system.slice/tailscaled.service",
    "14": "0::/user.slice/user-1010.slice/user@1010.service/tmux-spawn-1.scope",
    "15": "0::/user.slice/user-0.slice/user@0.service/app.slice/sunshine.service",
}


class Map(unittest.TestCase):
    def setUp(self):
        self.ports = m.listeners(SS, [22], CGROUPS.__getitem__)

    def test_who_gets_to_a_port(self):
        self.assertEqual(self.ports[("site", None)], {3001: "rig"})
        self.assertEqual(self.ports[("sshd", None)], {22: "home"})
        self.assertEqual(self.ports[("ollama", None)], {11434: "tailnet"})
        self.assertEqual(self.ports[("sunshine", "0")], {47984: "tailnet"})

    def test_what_somebody_runs_by_hand_is_left_out(self):
        self.assertFalse([k for k in self.ports if "tmux" in k[0] or "claude" in k[0]])

    def test_a_service_has_its_address_walls_and_timer(self):
        live = {n: {"Description": n, "ActiveState": "active", "Type": t, "User": u, "ActiveEnterTimestampMonotonic": "1000000"} for n, t, u in [("site", "simple", "web"), ("backup", "oneshot", "")]}
        addresses = m.serves({"Web": {"rig.ts.net:8443": {"Handlers": {"/": {"Proxy": "http://127.0.0.1:3001"}}}}})
        timers = [{"activates": "backup.service", "last": 5_000_000, "next": None}]
        backup, site = m.services(DECLARED, live, {k: v for k, v in self.ports.items() if k[1] is None}, addresses, timers, 100.0)
        self.assertEqual(site["ports"], [{"port": 3001, "reach": "rig", "address": "https://rig.ts.net:8443", "root_only": True}])
        self.assertEqual((site["may_reach"], site["since"], site["kind"]), ([8787], 101_000, "always"))
        self.assertEqual((backup["kind"], backup["last"], backup["next"], backup["user"]), ("timer", 5000, None, "root"))
        root, web = m.users(DECLARED, [site, backup], {"root": "/bin/bash", "web": "/bin/nologin"})
        self.assertEqual((root["signs_in"], root["runs"], web["signs_in"], web["runs"]), (True, [], False, ["site"]))
        text = m.as_text({"at": 0, "services": [site, backup], "users": [root, web], "open_at_home": {"tcp": [22], "udp": []}, "versions": []}, ["3001"], 200)
        self.assertIn("https://rig.ts.net:8443", text)
        self.assertNotIn("backup", text)


if __name__ == "__main__":
    unittest.main()
