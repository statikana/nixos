"""python3 -m unittest test_lectures (in this folder)"""

import contextlib
import io
import json
import sqlite3
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import lectures as l


def literal_lz4(data: bytes) -> bytes:
    """One LZ4 sequence of literals only: valid input for lz4_block."""
    n = len(data)
    if n < 15:
        return bytes([n << 4]) + data
    rest, out = n - 15, bytearray([0xF0])
    while rest >= 255:
        out.append(255)
        rest -= 255
    out.append(rest)
    return bytes(out) + data


class Leccap(unittest.TestCase):
    def test_short_course_names(self):
        self.assertEqual(l.short_course("EECS 498 004 FA 2026"), "EECS 498")
        self.assertEqual(l.short_course("EECS 498 004 - Fall 2026"), "EECS 498")
        self.assertEqual(l.short_course("Physics 241 FA 2026"), "PHYSICS 241")

    def test_signed_video_address_keeps_its_signature(self):
        page = '{"mp4":"https:\\/\\/bucket.s3.amazonaws.com\\/r\\/main.mp4?X-Amz-Credential=a\\u0026X-Amz-Signature=b"}'
        self.assertEqual(l.leccap_video(page, "https://leccap.engin.umich.edu/leccap/player/r/x"), "https://bucket.s3.amazonaws.com/r/main.mp4?X-Amz-Credential=a&X-Amz-Signature=b")

    def test_agent_from_firefox_version(self):
        with tempfile.TemporaryDirectory() as tmp:
            prof = Path(tmp) / ".config/mozilla/firefox/x.default"
            prof.mkdir(parents=True)
            (prof / "compatibility.ini").write_text("[Compatibility]\nLastVersion=161.0_20261118180411/20261118180411\n")
            self.assertIn("Firefox/161.0", l.firefox_agent(Path(tmp)))

    def test_recordings_from_the_page_list(self):
        page = 'var liveRecordings = [];\nvar recordings = [{"id":534397,"title":"Lecture recorded on 8\\/31\\/2026","date":"8\\/31\\/2026 \\u2022 4:30 PM","url":"\\/leccap\\/player\\/r\\/R7VbEs"}];\n'
        self.assertEqual(l.leccap_recordings(page, "https://leccap.engin.umich.edu/leccap/site/x"), [
            {"player": "https://leccap.engin.umich.edu/leccap/player/r/R7VbEs", "day": "2026-08-31", "id": "534397"}
        ])


class SessionCookies(unittest.TestCase):
    def test_lz4_copies_back_references(self):
        # "abcabcabca": 3 literals, then a match 3 back of length 7 (token 0x33: 3 literals, 3+4 match).
        self.assertEqual(l.lz4_block(bytes([0x33]) + b"abc" + bytes([3, 0])), b"abcabcabca")

    def test_canvas_sign_in_from_the_session_restore_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            profile = Path(tmp) / ".config/mozilla/firefox/x.default"
            (profile / "sessionstore-backups").mkdir(parents=True)
            sqlite3.connect(profile / "cookies.sqlite").execute("CREATE TABLE moz_cookies (host, path, name, value, isSecure, expiry)").connection.commit()
            doc = json.dumps({"cookies": [
                {"host": "umich.instructure.com", "path": "/", "name": "canvas_session", "value": "s3cret", "secure": True},
                {"host": ".example.com", "path": "/", "name": "tracker", "value": "x"},
            ]}).encode()
            (profile / "sessionstore-backups/recovery.jsonlz4").write_bytes(b"mozLz40\0" + len(doc).to_bytes(4, "little") + literal_lz4(doc))
            jar = l.firefox_cookies(Path(tmp))
            self.assertEqual({(c.domain, c.name) for c in jar}, {("umich.instructure.com", "canvas_session")})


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

    def test_the_canvas_page_as_a_file(self):
        page = l.canvas_page(
            {"id": 7, "name": "EECS 280 FA 2026", "syllabus_body": "<h2>Exams</h2><p>Two <b>exams</b>,\n in class.</p><script>x()</script><table><tr><th><p>Midterm</p></th><td><p>Nov 2</p></td></tr><tr><td>Final</td><td>Dec 14</td></tr></table><ul><li>No &amp; phones</li></ul>"},
            [{"name": "Final Exam", "due_at": "2026-12-14T15:30:00Z", "points_possible": 100.0}, {"name": "Lab 1 ", "due_at": "2026-09-05T03:59:59Z"}, {"name": "Survey", "due_at": None}],
        )
        self.assertEqual(page, """# EECS 280 FA 2026 on Canvas

https://umich.instructure.com/courses/7

## Syllabus

#### Exams

Two exams, in class.

Midterm | Nov 2
Final | Dec 14

- No & phones

## Due

- 2026-09-04 23:59 Lab 1
- 2026-12-14 10:30 Final Exam (100 points)

## Without a date

- Survey
""")
        self.assertEqual(l.canvas_page({"id": 7, "name": "Empty"}, []), "")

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


class FakeWeb:
    """Two courses on Canvas, one with a Leccap page; what it refuses is up to the test."""

    def __init__(self, refuse=()):
        self.refuse, self.asked = refuse, []

    def check(self, url):
        self.asked.append(url)
        for host in self.refuse:
            if host in url:
                raise l.NeedSignIn(host)

    def canvas(self, path, **_):
        self.check(f"{l.CANVAS}/{path}")
        if path == "courses":
            return [{"id": 1, "course_code": "EECS 370 001 WN 2027", "syllabus_body": ""}, {"id": 2, "course_code": "Michigan Dining"}]
        if path == "courses/1/assignments":
            return [{"name": "Final", "due_at": "2027-04-20T12:00:00Z"}]
        if path == "courses/1/files":
            return [{"display_name": "Lecture 1.pdf", "url": "https://umich.instructure.com/f/1", "size": 3, "modified_at": "2027-01-08T12:00:00Z"}]
        return []

    def text(self, url):
        self.check(url)
        if "/player/" in url:
            return 'x "https://h.umich.edu/a/main.mp4" y'
        if "/site/" in url:
            return '<h1>EECS 370 Winter 2027</h1><a href="/leccap/player/r/AbC123">Watch</a> <span>Fri, Jan 8, 2027</span>'
        return '<a href="/leccap/site/xyz">EECS 370</a>'


class ByItself(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.dest = Path(t.name)
        for name, value in {"DEST": self.dest, "connected": lambda: True, "firefox_cookies": lambda: None, "download": self.save}.items():
            p = unittest.mock.patch.object(l, name, value)
            p.start()
            self.addCleanup(p.stop)
        self.told = []

    def save(self, web, url, dest):
        web.check(url)
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(url)

    def run_auto(self, web):
        with unittest.mock.patch.object(l, "Web", lambda _: web), contextlib.redirect_stdout(io.StringIO()):
            self.told.clear()
            self.assertEqual(l.main(["auto"], self.told.append), 0)
        return [str(p.relative_to(self.dest)) for p in sorted(self.dest.rglob("*")) if p.is_file()]

    def test_everything_new_once(self):
        until = 1808222400000  # 20 April 2027, noon UTC
        files = self.run_auto(FakeWeb())
        self.assertEqual(files, ["EECS 370/2027-01-08 lecture.mp4", "EECS 370/Canvas.md", "EECS 370/Lecture 1.pdf"])
        self.assertEqual(self.told, [{"until": until, "folders": ["EECS 370"], "needs": ""}, {"until": until, "needs": ""}])
        self.assertEqual((self.dest / "EECS 370/Lecture 1.pdf").stat().st_mtime, 1799409600)
        self.assertEqual(self.run_auto(FakeWeb()), files)
        self.assertEqual(self.told, [{"until": until, "needs": ""}])

    def test_without_a_sign_in(self):
        self.assertEqual(self.run_auto(FakeWeb(refuse=["instructure.com"])), [])
        self.assertEqual(self.told, [{"needs": "instructure.com"}])
        # Leccap alone: the slides come, and the site hears who wants a sign-in.
        self.assertEqual(self.run_auto(FakeWeb(refuse=[l.LECCAP])), ["EECS 370/Canvas.md", "EECS 370/Lecture 1.pdf"])
        self.assertEqual(self.told[-1]["needs"], l.LECCAP)

    def test_leccap_is_asked_once(self):
        web = l.Web(l.http.cookiejar.CookieJar())
        refused = unittest.mock.Mock(side_effect=l.urllib.error.HTTPError("u", 403, "no", {}, None))
        web.opener.open, web.LECCAP_PAUSE = refused, 0
        for _ in range(3):
            self.assertRaises(l.NeedSignIn, web.text, f"https://{l.LECCAP}/leccap/")
        self.assertEqual(refused.call_count, 1)


if __name__ == "__main__":
    unittest.main()
