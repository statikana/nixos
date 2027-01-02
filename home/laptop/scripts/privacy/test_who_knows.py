"""cd home/laptop/scripts/privacy && python3 -m unittest"""

import unittest

from who_knows import ALL, LOCKS, NONE, PART, Facts, describe, gets_out, is_home, pill, plan, refused, rig_lines, short_org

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

    def test_tor(self):
        view = self.check([], "hidden", route="direct", tor=True, **PLAIN)
        self.assertIn("Tor use", party(view, "Acme").text)

    def test_tor_in_a_tunnel_hides_tor_from_the_isp(self):
        for route, sees_tor in (("rig", "Mullvad"), ("warp", "Cloudflare WARP")):
            view = self.check([], "hidden", route=route, tor=True, warp_up=route == "warp", **PLAIN)
            self.assertEqual([p.name for p in view.parties if "Tor use" in p.text], [sees_tor])
            self.assertEqual(party(view, "Tor relays").you, NONE)
            self.assertEqual(view.path[-2:], ["Tor", "internet"])

    def test_cloudflare_is_at_both_ends_of_tor_in_warp(self):
        view = describe(Facts(route="warp", tor=True, warp_up=True, **PLAIN))
        self.assertEqual((party(view, "Cloudflare WARP").you, party(view, "Cloudflare WARP").sites), (ALL, PART))

    def test_a_tunnel_nobody_told_this_about(self):
        self.check(["wg7", "Cloudflare"], "hidden", route="other", dev="wg7", **PLAIN)


class SomethingIsWrong(unittest.TestCase):
    def test_on_but_going_around(self):
        self.assertEqual(describe(Facts(route="direct", warp_up=True, **PLAIN)).level, "alarm")

    def test_not_knowing_the_address_is_no_alarm(self):
        self.assertEqual(describe(Facts(route="warp", warp_up=True)).level, "hidden")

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

    def test_what_gets_out(self):
        for route, locks in {
            "direct": "off tls",
            "other": "off tls",
            "warp": "off tls tunnel",
            "rig": "off tls tunnel mullvad",
        }.items():
            self.assertEqual([x for x in LOCKS if gets_out(Facts(route=route, lock=x))], locks.split(), route)
            for lock in LOCKS:
                self.assertTrue(gets_out(Facts(route=route, tor=True, lock=lock)))
                inside = gets_out(Facts(route=route, tor=True, tor_lock=True, lock=lock))
                self.assertEqual(inside, route in ("warp", "rig"), (route, lock))

    def test_nothing_gets_out_says_so_and_names_nobody(self):
        for short, facts in (
            ("blocked", Facts(route="direct", lock="tunnel")),
            ("blocked", Facts(route="warp", warp_up=True, lock="mullvad")),
            ("blocked", Facts(route="rig", lock="tor")),
            ("blocked", Facts(route="direct", tor=True, tor_lock=True, **PLAIN)),
            ("blocked", Facts(route="direct", lock="tls", dns="plain", **PLAIN)),
            # No address: the rig rejects it
            ("no answer", Facts(route="rig", lock="mullvad")),
            ("no answer", Facts(route="rig", tor=True)),
        ):
            view = describe(facts)
            self.assertEqual((view.level, view.parties), ("alarm", []), facts)
            self.assertIn(short, pill(facts, view)["text"])

    def test_a_lock_that_fits_changes_nothing_else(self):
        for facts in ({"route": "direct", **PLAIN}, {"route": "rig", **VPN}):
            self.assertEqual(describe(Facts(lock="tls", **facts)), describe(Facts(**facts)))
            self.assertIn("󰌾", pill(Facts(lock="tls", **facts), describe(Facts(**facts)))["text"])

    def test_a_lock_that_leaks_is_an_alarm(self):
        view = describe(Facts(route="rig", lock="mullvad", **PLAIN))
        self.assertEqual(view.level, "alarm")
        self.assertIn("leaking", view.headline)


class Plan(unittest.TestCase):
    def check(self, what, steps, **facts):
        self.assertEqual(plan(Facts(**facts), *what.split()), steps, (what, facts))

    def test_without_locks_it_does_what_it_says(self):
        for what in ("direct", "rig", "warp", "tor on", "dns doh", "dns network"):
            self.check(what, [what], route="direct")
        self.check("toggle-rig", ["rig"], route="direct")
        self.check("toggle-rig", ["direct"], route="rig")
        self.check("warp", ["warp"], route="rig", tor=True)

    def test_a_lock_comes_first_and_brings_a_way_out(self):
        self.check("lock tls", ["lock tls"], route="direct")
        self.check("lock tls", ["lock tls", "dns doh"], route="direct", dns="plain")
        self.check("lock tunnel", ["lock tunnel", "rig"], route="direct")
        self.check("lock tunnel", ["lock tunnel"], route="warp")
        self.check("lock mullvad", ["lock mullvad", "rig"], route="warp")
        self.check("lock mullvad", ["lock mullvad"], route="warp", tor=True)
        self.check("lock tor", ["lock tor", "tor on"], route="direct")
        self.check("lock tor", ["lock tor", "rig", "tor on"], route="direct", tor_lock=True)
        self.check("lock off", ["lock off"], route="rig", tor=True, lock="tor")

    def test_tor_locked_brings_a_tunnel_first(self):
        self.check("tor on", ["rig", "tor on"], route="direct", tor_lock=True)
        self.check("tor on", ["tor on"], route="warp", tor_lock=True)
        self.check("tor-lock on", ["tor-lock on", "rig"], route="direct", tor=True)
        self.check("tor-lock on", ["tor-lock on"], route="direct")
        self.check("tor-lock off", ["tor-lock off"], route="rig", tor=True, tor_lock=True)

    def test_tor_browser_has_a_daemon_for_as_long_as_its_open(self):
        self.check("tor-daemon start", ["tor-daemon start"], route="direct")
        self.check("tor-daemon start", ["rig", "tor-daemon start"], route="direct", tor_lock=True)
        self.check("tor-daemon start", ["tor-daemon start"], route="warp", tor_lock=True)
        self.check("tor-daemon stop", ["tor-daemon stop"], route="direct")
        self.check("tor-daemon stop", [], route="direct", browser=True)  # another window of it
        self.check("tor-daemon stop", [], route="direct", tor=True)
        self.check("tor off", ["tor off", "tor-daemon stop"], route="direct", tor=True)
        self.check("tor off", ["tor off"], route="direct", tor=True, browser=True)

    def test_a_lock_refuses_what_it_would_reject(self):
        for what, facts in (
            ("direct", Facts(route="rig", lock="tunnel")),
            ("toggle-rig", Facts(route="rig", lock="tunnel")),
            ("warp", Facts(route="rig", lock="mullvad")),
            ("tor off", Facts(route="rig", tor=True, lock="tor")),
            ("tor off", Facts(route="warp", tor=True, lock="mullvad")),
            ("direct", Facts(route="rig", tor=True, tor_lock=True)),
            ("dns network", Facts(route="direct", lock="tls")),
            ("dns network", Facts(route="direct", tor=True)),
        ):
            self.assertTrue(refused(facts, *what.split()), (what, facts))
        self.assertEqual(refused(Facts(route="rig", tor=True, lock="tor"), "direct"), "")

    def test_whatever_it_plans_gets_out(self):
        """Every state that works, and everything that can be asked: what comes of it works too."""
        asks = ["direct", "rig", "warp", "tor on", "tor off", "tor-lock on", "tor-lock off", *(f"lock {x}" for x in LOCKS)]
        for route in ("direct", "rig", "warp"):
            for tor in (False, True):
                for lock in LOCKS:
                    for tor_lock in (False, True):
                        f = Facts(route=route, tor=tor, lock=lock, tor_lock=tor_lock)
                        for what in asks if gets_out(f) else ():
                            if refused(f, *what.split()):
                                self.assertFalse(what.startswith(("lock", "tor-lock")) or what == "tor on", (f, what))
                                continue
                            after = dict(route=route, tor=tor, lock=lock, tor_lock=tor_lock)
                            for step in plan(f, *what.split()):
                                name, _, value = step.partition(" ")
                                if name in ("tor", "tor-lock"):
                                    after[name.replace("-", "_")] = value == "on"
                                elif name == "lock":
                                    after["lock"] = value
                                elif name != "tor-daemon":
                                    after["route"] = name
                            self.assertTrue(gets_out(Facts(**after)), (f, what, after))

    def test_nonsense(self):
        for what in ("", "mullvad", "tor", "lock", "lock x", "direct now"):
            self.assertRaises(ValueError, plan, Facts(), *what.split())


class Pill(unittest.TestCase):
    def test_names_cant_break_the_markup(self):
        facts = Facts(route="warp", network="Tom & <Jerry>", **PLAIN)
        self.assertIn("Tom &amp; &lt;Jerry&gt;", pill(facts, describe(facts))["tooltip"])

    def test_none(self):
        facts = Facts(route="direct", tor=True, **PLAIN)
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
        self.assertEqual([x[2] for x in rig_lines("plain\nplain\nplain\nactive\nfailed\n")], ["seen", "seen", "alarm"])
        self.assertEqual([x[2] for x in rig_lines("plain\nplain\nplain\nactive\nactive\n")], ["seen", "seen", "hidden"])
        self.assertEqual([x[2] for x in rig_lines("vpn\nvpn\nvpn\nactive\nactive\n")], ["hidden", "hidden", "hidden"])
        self.assertEqual([x[2] for x in rig_lines("vpn\nplain\nvpn\nactive\nactive\n")], ["hidden", "seen", "hidden"])
        self.assertEqual([x[2] for x in rig_lines("plain\nplain\nplain\ninactive\nactive\n")], ["seen", "seen", "hidden"])
        self.assertEqual(rig_lines("")[0][2], "unknown")


if __name__ == "__main__":
    unittest.main()
