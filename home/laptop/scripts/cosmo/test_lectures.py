"""python3 -m unittest test_lectures (in this folder)"""

import sqlite3
import tempfile
import unittest
from pathlib import Path

import lectures as l


class Pages(unittest.TestCase):
    def test_dates_and_names(self):
        self.assertEqual([l.day_in(x) for x in ("on Nov 9, 2026 at", "2026/1/5", "November 11 2026", "Foo 1 2026")], ["2026-11-09", "2026-01-05", "2026-11-11", ""])
        self.assertEqual(l.safe('../a:b/"c".'), "a b c")

    def test_leccap(self):
        page = '<div class="t">Lecture</div><a href="/leccap/player/r/AbC123">Watch</a> <span>Mon, Nov 9, 2026</span><a href="/leccap/player/r/AbC123">again</a>'
        self.assertEqual(l.leccap_recordings(page, "https://leccap.engin.umich.edu/leccap/site/x"), [{"player": "https://leccap.engin.umich.edu/leccap/player/r/AbC123", "day": "2026-11-09", "id": "AbC123"}])
        self.assertEqual(l.leccap_video('x "https:\\/\\/h.umich.edu\\/a\\/main.mp4?k=1&amp;b=2" y', ""), "https://h.umich.edu/a/main.mp4?k=1&b=2")
        self.assertEqual(l.leccap_video('mediaPrefix: "//m.umich.edu/p/", name: "v.mp4"', "https://leccap.engin.umich.edu/x"), "https://m.umich.edu/p/v.mp4")
        self.assertEqual(l.leccap_video("nothing", ""), "")

    def test_only_university_cookies(self):
        with tempfile.TemporaryDirectory() as t:
            d = Path(t) / ".mozilla/firefox/x.default"
            d.mkdir(parents=True)
            con = sqlite3.connect(d / "cookies.sqlite")
            con.execute("CREATE TABLE moz_cookies (host, path, name, value, isSecure, expiry)")
            con.executemany("INSERT INTO moz_cookies VALUES (?, '/', 'n', 'v', 1, 0)", [(".umich.edu",), ("umich.instructure.com",), ("bank.com",), ("notumich.edu",), ("umich.edu.evil.com",)])
            con.commit()
            con.close()
            self.assertEqual(sorted(c.domain for c in l.firefox_cookies(Path(t))), [".umich.edu", "umich.instructure.com"])


if __name__ == "__main__":
    unittest.main()
