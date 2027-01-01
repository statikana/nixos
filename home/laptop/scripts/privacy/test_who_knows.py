"""cd home/laptop/scripts/privacy && python3 -m unittest"""

import unittest

from who_knows import ALL, LOCKS, NONE, Facts, better, describe, fits, is_home, pill, rig_lines, short_org

PLAIN = {"isp": "Acme", "home_isp": "Acme", "ip": "192.0.2.1", "place": "Holland, United States", "org": "Acme"}
VPN = PLAIN | {"ip": "198.51.100.7", "place": "Chicago, United States", "org": "Host", "mullvad": True}


def party(view, name):
    return next(p for p in view.parties if p.name.startswith(name))


class WhoWatches(unittest.TestCase):
    """Who knows both who you are and where you go: what the pill says."""

    def check(self, watchers, level, **facts):
        view = describe(Facts(**facts))
        self.assertEqual(view.watchers, watchers)
        self.assertEqual(view.level, level)
        return view

    def test_direct(self):
        self.check(["ISP", "Cloudflare"], "seen", route="direct", **PLAIN)

    def test_direct_with_the_networks_dns(self):
        view = self.check(["ISP"], "alarm", route="direct", dns="plain", **PLAIN)
        self.assertIn("DNS", party(view, "Acme").text)

    def test_the_rig_at_home_hides_nothing(self):
        view = self.check(["ISP", "Cloudflare"], "seen", route="rig", at_home=True, **PLAIN)
        self.assertIn("no gain", view.headline)

    def test_the_rig_from_elsewhere_hides_it_from_the_wifi_only(self):
        view = self.check(["ISP", "Cloudflare"], "seen", route="rig", at_home=False, network="Cafe", **PLAIN)
        self.assertEqual((party(view, "Cafe").you, party(view, "Cafe").sites), (ALL, NONE))

    def test_the_rig_behind_mullvad(self):
        for at_home in (True, False):
            view = self.check(["Mullvad"], "hidden", route="rig", at_home=at_home, **VPN)
            self.assertEqual(party(view, "Acme").sites, NONE)
            self.assertEqual(party(view, "Cloudflare").you, NONE)

    def test_warp_is_cloudflare_for_everything(self):
        view = self.check(["Cloudflare"], "hidden", route="warp", warp_up=True, **PLAIN)
        self.assertEqual(len([p for p in view.parties if "Cloudflare" in p.name]), 1)

    def test_mullvad(self):
        self.check(["Mullvad"], "hidden", route="mullvad", **VPN)

    def test_tor(self):
        self.check([], "hidden", route="tor", **PLAIN)

    def test_a_tunnel_nobody_told_this_about(self):
        self.check(["wg7", "Cloudflare"], "hidden", route="other", dev="wg7", **PLAIN)


class SomethingIsWrong(unittest.TestCase):
    def test_on_but_going_around(self):
        self.assertEqual(describe(Facts(route="direct", warp_up=True, **PLAIN)).level, "alarm")
        self.assertEqual(describe(Facts(route="mullvad", **PLAIN)).level, "alarm")

    def test_not_knowing_the_address_is_no_alarm(self):
        self.assertEqual(describe(Facts(route="mullvad")).level, "hidden")

    def test_no_way_out(self):
        for facts in (Facts(route="offline"), Facts(route="rig", exit_online=False)):
            view = describe(facts)
            self.assertEqual((view.level, view.parties), ("alarm", []))
            self.assertTrue(pill(facts, view)["text"])

    def test_dead_dns(self):
        self.assertEqual(describe(Facts(route="direct", dns="dead", **PLAIN)).level, "alarm")


class Lock(unittest.TestCase):
    """What the kernel lets through is tried in modules/laptop/networking/egress-lock/_test.nix, and
    this has to say the same."""

    def test_what_fits(self):
        for way, locks in {
            "dhcp": "off",
            "direct": "off tls",
            "other": "off tls",
            "warp": "off tls tunnel",
            "rig": "off tls tunnel mullvad",
            "tor": "off tls tunnel mullvad tor",
        }.items():
            self.assertEqual([x for x in LOCKS if fits(way, x)], locks.split(), way)

    def test_blocked_says_so_and_names_nobody(self):
        for facts in (
            Facts(route="direct", lock="tunnel"),
            Facts(route="warp", warp_up=True, lock="mullvad"),
            Facts(route="rig", lock="tor"),
            Facts(route="rig", lock="mullvad"),  # no address: the rig rejects it
            Facts(route="direct", lock="tls", dns="plain", **PLAIN),
        ):
            view = describe(facts)
            self.assertEqual((view.level, view.parties), ("alarm", []), facts)
            self.assertIn("blocked", pill(facts, view)["text"])

    def test_a_lock_that_fits_changes_nothing_else(self):
        for facts in ({"route": "direct", **PLAIN}, {"route": "rig", **VPN}):
            self.assertEqual(describe(Facts(lock="tls", **facts)), describe(Facts(**facts)))
            self.assertIn("󰌾", pill(Facts(lock="tls", **facts), describe(Facts(**facts)))["text"])

    def test_a_lock_that_leaks_is_an_alarm(self):
        view = describe(Facts(route="rig", lock="mullvad", **PLAIN))
        self.assertEqual(view.level, "alarm")
        self.assertIn("leaking", view.headline)

    def test_locking_switches_only_when_it_has_to(self):
        self.assertEqual(better(Facts(route="direct"), "tls"), "")
        self.assertEqual(better(Facts(route="direct", dns="plain"), "tls"), "dns doh")
        self.assertEqual(better(Facts(route="direct", dns="plain"), "off"), "")
        self.assertEqual(better(Facts(route="direct"), "tunnel"), "rig")
        self.assertEqual(better(Facts(route="warp"), "tunnel"), "")
        self.assertEqual(better(Facts(route="warp"), "mullvad"), "rig")
        self.assertEqual(better(Facts(route="rig"), "tor"), "tor")
        self.assertEqual(better(Facts(route="tor"), "mullvad"), "")


class Pill(unittest.TestCase):
    def test_names_cant_break_the_markup(self):
        facts = Facts(route="warp", network="Tom & <Jerry>", **PLAIN)
        self.assertIn("Tom &amp; &lt;Jerry&gt;", pill(facts, describe(facts))["tooltip"])

    def test_none(self):
        facts = Facts(route="tor", **PLAIN)
        self.assertIn("none", pill(facts, describe(facts))["text"])


class Reading(unittest.TestCase):
    def test_home_is_where_the_rig_is_on_the_same_network(self):
        self.assertTrue(is_home({"CurAddr": "192.168.1.9:41641"}))
        self.assertFalse(is_home({"CurAddr": "8.8.8.8:41641", "Relay": "ord"}))
        self.assertFalse(is_home({"CurAddr": "", "Relay": "ord", "Active": True}))
        self.assertTrue(is_home({"CurAddr": "", "Relay": "ord", "Active": False}))

    def test_company_names(self):
        self.assertEqual(short_org("Charter Communications LLC"), "Charter Communications")
        self.assertEqual(short_org("Cloudflare, Inc."), "Cloudflare")
        self.assertEqual(short_org(None), "")

    def test_the_rig(self):
        self.assertEqual([x[2] for x in rig_lines("plain\nplain\nplain\nactive\n")], ["seen", "seen", "alarm"])
        self.assertEqual([x[2] for x in rig_lines("vpn\nvpn\nvpn\nactive\n")], ["hidden", "hidden", "hidden"])
        self.assertEqual([x[2] for x in rig_lines("vpn\nplain\nvpn\nactive\n")], ["hidden", "seen", "hidden"])
        self.assertEqual([x[2] for x in rig_lines("plain\nplain\nplain\ninactive\n")], ["seen", "seen", "hidden"])
        self.assertEqual(rig_lines("")[0][2], "unknown")


if __name__ == "__main__":
    unittest.main()
