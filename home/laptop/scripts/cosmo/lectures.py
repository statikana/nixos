"""cosmo lectures: lecture recordings and slides from Canvas and Leccap, saved to ~/Cosmo/Lectures.

  cosmo lectures              list what's new in your active courses
  cosmo lectures get          download it all
  cosmo lectures get WORD     only what has WORD in its course or name

Each course also gets a Canvas.md: its syllabus page, and every assignment with the day it's due. Ask
answers from it, and Cosmo's Notes show the exams it names.

Uses the sign-in your Firefox already has: open Canvas (and Leccap once) there first. The cookies are
read on this machine (the saved ones, and the session-only ones from Firefox's session restore file,
which is where Canvas keeps its sign-in) and sent only to the university's own sites. In Cosmo, "Make lecture notes" on
a recording does the rest.
"""

from __future__ import annotations

import datetime
import html
import html.parser
import http.cookiejar
import json
import os
import re
import shutil
import sqlite3
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from zoneinfo import ZoneInfo

CANVAS = "https://umich.instructure.com"
LECCAP = "leccap.engin.umich.edu"
HOSTS = ("instructure.com", "umich.edu")
DEST = Path.home() / "Cosmo/Lectures"
VIDEO, SLIDES = {".mp4", ".mov", ".mkv", ".webm", ".m4v"}, {".pdf", ".pptx", ".ppt"}
MONTHS = "jan feb mar apr may jun jul aug sep oct nov dec".split()


class NeedSignIn(Exception):
    pass


def ours(host: str) -> bool:
    host = host.lstrip(".").lower()
    return any(host == h or host.endswith("." + h) for h in HOSTS)


def lz4_block(src: bytes) -> bytes:
    """Decompress one LZ4 block (the format inside Firefox's .jsonlz4 files)."""
    out, i = bytearray(), 0
    while i < len(src):
        token = src[i]
        i += 1
        n = token >> 4
        if n == 15:
            while True:
                b = src[i]
                i += 1
                n += b
                if b != 255:
                    break
        out += src[i : i + n]
        i += n
        if i >= len(src):
            break
        back = src[i] | src[i + 1] << 8
        i += 2
        m = token & 15
        if m == 15:
            while True:
                b = src[i]
                i += 1
                m += b
                if b != 255:
                    break
        start = len(out) - back
        for k in range(m + 4):
            out.append(out[start + k])
    return bytes(out)


def read_mozlz4(path: Path) -> bytes:
    data = path.read_bytes()
    if data[:8] != b"mozLz40\0":
        raise ValueError(f"{path} isn't a mozlz4 file")
    return lz4_block(data[12:])


def session_cookies(profile: Path) -> list[tuple[str, str, str, str, bool]]:
    """Session-only cookies (host, path, name, value, secure) from a running Firefox's session restore file."""
    for name in ("recovery.jsonlz4", "recovery.baklz4"):
        f = profile / "sessionstore-backups" / name
        try:
            cookies = json.loads(read_mozlz4(f)).get("cookies", [])
        except (OSError, ValueError):
            continue
        return [(c.get("host", ""), c.get("path", "/"), c.get("name", ""), c.get("value", ""), bool(c.get("secure"))) for c in cookies]
    return []


def firefox_cookies(home: Path = Path.home()) -> http.cookiejar.CookieJar:
    jar = http.cookiejar.CookieJar()
    for base in (home / ".config/mozilla/firefox", home / ".mozilla/firefox"):
        for db in base.glob("*/cookies.sqlite"):
            # Firefox has it open: read a copy, with what isn't merged in yet.
            with tempfile.TemporaryDirectory() as tmp:
                for f in db.parent.glob("cookies.sqlite*"):
                    shutil.copy2(f, tmp)
                con = sqlite3.connect(Path(tmp) / "cookies.sqlite")
                rows = con.execute("SELECT host, path, name, value, isSecure, expiry FROM moz_cookies").fetchall()
                con.close()
            rows = [(h, p, n, v, s) for h, p, n, v, s, _ in rows] + session_cookies(db.parent)
            for host, path, name, value, secure in rows:
                if ours(host):
                    jar.set_cookie(http.cookiejar.Cookie(0, name, value, None, False, host, True, host.startswith("."), path, True, bool(secure), None, False, None, None, {}))
    return jar


def firefox_agent(home: Path = Path.home()) -> str:
    """The User-Agent of the Firefox whose cookies these are. Cloudflare's clearance (Leccap) only
    holds for the browser that earned it."""
    for base in (home / ".config/mozilla/firefox", home / ".mozilla/firefox"):
        for ini in base.glob("*/compatibility.ini"):
            if m := re.search(r"LastVersion=(\d+)", ini.read_text(errors="replace")):
                return f"Mozilla/5.0 (X11; Linux x86_64; rv:{m[1]}.0) Gecko/20100101 Firefox/{m[1]}.0"
    return "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0"


class Web:
    # Seconds between two requests to Leccap: a quick burst of them gets a Cloudflare challenge,
    # which only a browser can answer.
    LECCAP_PAUSE = 3.0

    def __init__(self, jar: http.cookiejar.CookieJar) -> None:
        self.opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
        self.opener.addheaders = [("User-Agent", firefox_agent())]
        self.last_leccap = 0.0

    def open(self, url: str):
        if LECCAP in url:
            time.sleep(max(0.0, self.last_leccap + self.LECCAP_PAUSE - time.monotonic()))
            self.last_leccap = time.monotonic()
        try:
            res = self.opener.open(url, timeout=60)
        except urllib.error.HTTPError as e:
            if e.code in (401, 403):
                raise NeedSignIn(urllib.parse.urlsplit(url).netloc) from None
            raise
        if re.search(r"weblogin|shibboleth|/login", res.url):
            raise NeedSignIn(urllib.parse.urlsplit(url).netloc)
        return res

    def text(self, url: str) -> str:
        with self.open(url) as r:
            return r.read().decode(errors="replace")

    def canvas(self, path: str, **params: str) -> list | dict:
        url: str | None = f"{CANVAS}/api/v1/{path}?" + urllib.parse.urlencode({"per_page": 100, **params}, doseq=True)
        out: list = []
        while url:
            with self.open(url) as r:
                data = json.loads(r.read().decode().removeprefix("while(1);"))
                more = re.search(r'<([^>]+)>;\s*rel="next"', r.headers.get("Link", ""))
            if not isinstance(data, list):
                return data
            out += data
            url = more.group(1) if more else None
        return out


def day_in(text: str) -> str:
    if m := re.search(r"\b(20\d\d)[-/](\d\d?)[-/](\d\d?)\b", text):
        return f"{m[1]}-{int(m[2]):02d}-{int(m[3]):02d}"
    if m := re.search(r"\b([A-Z][a-z]{2})[a-z]*\.? (\d\d?),? (20\d\d)\b", text):
        if m[1].lower() in MONTHS:
            return f"{m[3]}-{MONTHS.index(m[1].lower()) + 1:02d}-{int(m[2]):02d}"
    return ""


def safe(name: str) -> str:
    return re.sub(r"\s+", " ", re.sub(r'[\x00-\x1f<>:"/\\|?*]', " ", name)).strip(" .")[:120] or "untitled"


def short_course(name: str) -> str:
    """The folder a course's files go in: 'EECS 498 004 FA 2026' and 'EECS 498 004 - Fall 2026' are both 'EECS 498'."""
    m = re.match(r"\s*([A-Za-z]+)\s*(\d{3})\b", name)
    return f"{m[1].upper()} {m[2]}" if m else safe(name)


def leccap_recordings(page: str, base: str) -> list[dict]:
    """The recordings on a Leccap course page: the page's own list (`var recordings = [...]`), else its links."""
    if m := re.search(r"var\s+recordings\s*=\s*(\[.*?\]);\s*\n", page, re.S):
        try:
            listed = json.loads(m[1])
        except ValueError:
            listed = []
        out = []
        for r in listed:
            d = re.match(r"(\d\d?)/(\d\d?)/(20\d\d)", r.get("date") or "")
            day = f"{d[3]}-{int(d[1]):02d}-{int(d[2]):02d}" if d else day_in(r.get("title") or "")
            out.append({"player": urllib.parse.urljoin(base, r.get("url") or ""), "day": day, "id": str(r.get("id") or r.get("url"))})
        if out:
            return out
    out: dict[str, dict] = {}
    for m in re.finditer(r'href=["\']([^"\']*/leccap/player/r/([\w-]+)[^"\']*)["\']', page):
        around = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", html.unescape(page[max(0, m.start() - 200) : m.end() + 500])))
        out.setdefault(m[2], {"player": urllib.parse.urljoin(base, m[1]), "day": day_in(around), "id": m[2]})
    return list(out.values())


def leccap_video(page: str, base: str) -> str:
    """The video behind a Leccap player page, '' if it isn't found."""
    # JSON in the page escapes "/" and "&" (\u0026): a signed S3 address loses its signature otherwise.
    page = re.sub(r"\\u([0-9a-fA-F]{4})", lambda m: chr(int(m[1], 16)), html.unescape(page).replace("\\/", "/"))
    if direct := re.findall(r'https?://[^\s"\'<>\\]+\.mp4(?:\?[^\s"\'<>\\]+)?', page):
        return min(direct, key=lambda u: ("composite" not in u and "main" not in u, len(u)))
    prefix = re.search(r'mediaPrefix["\']?\s*[:=]\s*["\']([^"\']+)', page)
    movie = re.search(r'["\']([^"\']+\.mp4)["\']', page)
    if prefix and movie:
        return urllib.parse.urljoin(urllib.parse.urljoin(base, prefix[1].rstrip("/") + "/"), movie[1].lstrip("/"))
    return ""


def course_items(web: Web, course: dict) -> list[dict]:
    cid, seen = course["id"], str(course.get("syllabus_body") or "")
    items = []
    for what in (f"courses/{cid}/tabs", f"courses/{cid}/modules"):
        try:
            seen += json.dumps(web.canvas(what, **({"include[]": "items"} if what.endswith("modules") else {})))
        except urllib.error.HTTPError:
            pass  # not every course has every part
    try:
        for f in web.canvas(f"courses/{cid}/files", sort="updated_at", order="desc"):
            ext = Path(f.get("display_name") or "").suffix.lower()
            if f.get("url") and ext in VIDEO | SLIDES:
                items.append({"name": safe(f["display_name"]), "url": f["url"], "size": f.get("size") or 0, "at": f.get("modified_at") or f.get("updated_at") or ""})
    except (urllib.error.HTTPError, NeedSignIn):
        pass
    for url in sorted(set(re.findall(rf"https?://{re.escape(LECCAP)}/leccap/(?:site|viewer)[^\s\"'<>\\)]*", html.unescape(seen)))):
        page = web.text(url)
        for r in leccap_recordings(page, url):
            items.append({"name": f"{r['day'] or r['id']} lecture.mp4", "player": r["player"], "size": 0})
    return items


class PageText(html.parser.HTMLParser):
    """What a page says, as Markdown: headings, lists and table rows stay, everything else is a paragraph.
    A table cell is one line, whatever is in it."""

    def __init__(self) -> None:
        super().__init__()
        self.out: list[str] = []
        self.hidden = self.cell = 0

    def handle_starttag(self, tag: str, attrs: list) -> None:
        self.hidden += tag in ("script", "style")
        self.cell += tag in ("td", "th")
        if self.cell:
            self.out.append(" ")
        elif re.fullmatch("h[1-6]", tag):
            self.out.append("\n\n" + "#" * min(6, int(tag[1]) + 2) + " ")
        elif tag in ("p", "div", "table", "ul", "ol"):
            self.out.append("\n\n")
        elif tag in ("br", "tr"):
            self.out.append("\n")
        elif tag == "li":
            self.out.append("\n- ")

    def handle_endtag(self, tag: str) -> None:
        self.hidden -= tag in ("script", "style") and self.hidden > 0
        if tag in ("td", "th"):
            self.cell = max(0, self.cell - 1)
            self.out.append(" | ")
        elif not self.cell and re.fullmatch("h[1-6]", tag):
            self.out.append("\n\n")

    def handle_data(self, data: str) -> None:
        if not self.hidden:
            self.out.append(re.sub(r"\s+", " ", data))


def page_text(page: str) -> str:
    p = PageText()
    p.feed(page)
    p.close()
    lines = [re.sub(r"[ \t]+", " ", x).strip(" |") for x in "".join(p.out).split("\n")]
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()


def canvas_page(course: dict, assignments: list[dict]) -> str:
    """A course's Canvas page as a file: the syllabus, and what's due when."""
    name = course.get("name") or course.get("course_code") or str(course["id"])
    dated, undated = [], []
    for a in assignments:
        points = f" ({a['points_possible']:g} points)" if a.get("points_possible") else ""
        if a.get("due_at"):
            due = datetime.datetime.fromisoformat(a["due_at"].replace("Z", "+00:00")).astimezone(ZoneInfo("America/Detroit"))
            dated.append(f"- {due:%Y-%m-%d %H:%M} {a['name'].strip()}{points}")
        else:
            undated.append(f"- {a['name'].strip()}{points}")
    parts = [f"# {name} on Canvas", f"{CANVAS}/courses/{course['id']}"]
    if syllabus := page_text(course.get("syllabus_body") or ""):
        parts += ["## Syllabus", syllabus]
    if dated:
        parts += ["## Due", "\n".join(sorted(dated))]
    if undated:
        parts += ["## Without a date", "\n".join(undated)]
    return "\n\n".join(parts) + "\n" if len(parts) > 2 else ""


def leccap_sites(web: Web) -> list[tuple[str, str]]:
    """(course folder, site address) for every course on your Leccap home page."""
    home = f"https://{LECCAP}/leccap/"
    out = []
    for path in sorted(set(re.findall(r"/leccap/site/[\w-]+", web.text(home)))):
        url = urllib.parse.urljoin(home, path)
        page = web.text(url)
        title = re.sub(r"<[^>]+>", "", html.unescape((re.findall(r"<h1[^>]*>(.*?)</h1>", page, re.S) or [path])[0])).strip()
        out.append((short_course(title), url))
    return out


def download(web: Web, url: str, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_name(f".{dest.name}.part")
    try:
        with web.open(url) as r, part.open("wb") as f:
            total, done = int(r.headers.get("Content-Length") or 0), 0
            while chunk := r.read(1 << 20):
                f.write(chunk)
                done += len(chunk)
                if total and sys.stdout.isatty():
                    print(f"\r  {done * 100 // total}% of {total >> 20} MB", end="", flush=True)
        if total and done != total:
            raise OSError("the download stopped partway")
        part.rename(dest)
    finally:
        part.unlink(missing_ok=True)
        if sys.stdout.isatty():
            print("\r\033[K", end="")


def main(args: list[str]) -> int:
    get, words = args[:1] == ["get"], [a.lower() for a in args[1:]]
    if args and not get:
        print(__doc__.strip())
        return 0 if args[0] in ("-h", "--help") else 2
    if get and not (DEST.parent.is_mount() and DEST.parent.is_dir()):
        print("cosmo: ~/Cosmo isn't connected. Is the rig on?", file=sys.stderr)
        return 1
    web = Web(firefox_cookies())
    try:
        courses = web.canvas("courses", enrollment_state="active", **{"include[]": "syllabus_body"})
    except NeedSignIn:
        print(f"cosmo: sign in to {CANVAS} in Firefox first", file=sys.stderr)
        return 1
    new = 0
    work: list[tuple[str, list[dict]]] = []
    for c in courses:
        name = short_course(c.get("course_code") or c.get("name") or str(c["id"]))
        try:
            if get and re.fullmatch(r"[A-Z]+ \d{3}", name) and all(w in f"{name} canvas.md".lower() for w in words):
                page, dest = canvas_page(c, web.canvas(f"courses/{c['id']}/assignments")), DEST / name / "Canvas.md"
                if page and (not dest.exists() or dest.read_text(encoding="utf-8") != page):
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    dest.write_text(page, encoding="utf-8")
                    print(f"{name}: Canvas.md, its syllabus and due dates")
            work.append((name, course_items(web, c)))
        except NeedSignIn as e:
            print(f"{name}: open https://{e} in Firefox once, then try again")
    # Leccap's own list of your courses, for recordings Canvas doesn't link to.
    try:
        for name, url in leccap_sites(web):
            work.append((name, [{"name": f"{r['day'] or r['id']} lecture.mp4", "player": r["player"], "size": 0} for r in leccap_recordings(web.text(url), url)]))
    except NeedSignIn as e:
        print(f"Leccap: open https://{e} in Firefox once, then try again")
    seen: set[Path] = set()
    for name, items in work:
        for it in items:
            dest = DEST / name / it["name"]
            if dest in seen or dest.exists() or not all(w in f"{name} {it['name']}".lower() for w in words):
                continue
            seen.add(dest)
            new += 1
            print(f"{name}: {it['name']}" + (f" ({it['size'] >> 20} MB)" if it["size"] >> 20 else ""))
            if get:
                try:
                    url = it.get("url") or leccap_video(web.text(it["player"]), it["player"])
                    if not url:
                        print("  couldn't find its video")
                        continue
                    download(web, url, dest)
                    # As old as it is on Canvas, so the latest version of a syllabus can be told.
                    if it.get("at"):
                        at = datetime.datetime.fromisoformat(it["at"].replace("Z", "+00:00")).timestamp()
                        os.utime(dest, (at, at))
                except NeedSignIn as e:
                    print(f"  failed: {e} wants a sign-in. Open https://{e} in Firefox once, then run this again.")
                    if LECCAP in str(e) or "amazonaws" in str(e):
                        print("Stopping here, so Leccap doesn't see a burst of refused requests.")
                        break
                except OSError as e:
                    print(f"  failed: {e}")
    print("Nothing new." if not new else "" if get else "`cosmo lectures get` downloads these.", end="\n" if not get or not new else "")
    return 0
