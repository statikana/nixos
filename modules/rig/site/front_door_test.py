"""python3 -m unittest modules/rig/site/front_door_test.py

Runs the real Caddy on the front door's rules (_front-door-caddyfile.nix), on free ports, with small
services behind it that say what reached them. Needs nix; CADDY picks another caddy than the flake's.
"""

import hashlib
import json
import os
import socket
import subprocess
import tempfile
import threading
import time
import unittest
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
SECRET = "not-the-real-secret"
EDGE = {
    "X-Origin-Auth": SECRET,
    "Cf-Ray": "1-DTW",
    "X-Peckhamr-Host": "peckhamr.com",
    "X-Peckhamr-Client-Ip": "203.0.113.7",
    "X-Peckhamr-Cf": '{"city":"Ann Arbor"}',
    "X-Forwarded-Proto": "https",
}
FORGED = {
    "X-Peckhamr-Via": "tailnet",
    "X-Peckhamr-User": "%7B%22id%22%3A%22ryan%22%7D",
    "X-Magic-Proxy-Secret": "guess",
}
FILE = bytes(range(256)) * 4096


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Service(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, name: str):
        super().__init__(("127.0.0.1", 0), Handler)
        self.name = name
        self.go_on = threading.Event()  # lets a stream send its second half
        self.left = threading.Event()  # the visitor of a stream is gone
        self.sockets: list[dict] = []
        threading.Thread(target=self.serve_forever, daemon=True).start()

    def handle_error(self, *_):
        pass


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server: Service

    def log_message(self, *_):
        pass

    def answer(self, status: int, body: bytes, **headers):
        self.send_response(status)
        for k, v in headers.items():
            self.send_header(k.replace("_", "-"), v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def seen(self) -> dict:
        return {"by": self.server.name, "path": self.path, "headers": {k.lower(): v for k, v in self.headers.items()}}

    def do_GET(self):
        if self.headers.get("Upgrade"):
            return self.upgrade()
        if self.path.endswith("/stream"):
            return self.stream()
        if self.path.endswith("/broken"):
            return self.answer(503, b"{}")
        if self.path.endswith("/untyped"):
            return self.answer(int(self.headers["Status"]), b"" if self.headers["Status"] == "304" else b"<html><script>alert(1)</script>")
        if self.path.endswith("/file"):
            start, end = (int(x) for x in self.headers["Range"].removeprefix("bytes=").split("-"))
            return self.answer(206, FILE[start : end + 1], Content_Range=f"bytes {start}-{end}/{len(FILE)}")
        self.answer(200, json.dumps(self.seen()).encode(), Content_Type="application/json")

    def do_PUT(self):
        digest, left = hashlib.sha256(), int(self.headers["Content-Length"])
        while left and (part := self.rfile.read(min(left, 1 << 20))):
            digest.update(part)
            left -= len(part)
        self.answer(200, digest.hexdigest().encode())

    def stream(self):
        self.send_response(200)
        self.send_header("Content-Type", self.headers["Accept"])
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        self.wfile.write(b"6\r\nfirst\n\r\n")
        self.wfile.flush()
        self.connection.settimeout(0.05)
        while not self.server.go_on.is_set():
            try:
                if self.connection.recv(1) == b"":
                    return self.server.left.set()
            except TimeoutError:
                pass
        self.wfile.write(b"7\r\nsecond\n\r\n0\r\n\r\n")

    def upgrade(self):
        self.server.sockets.append(self.seen())
        self.send_response(101)
        self.send_header("Connection", "Upgrade")
        self.send_header("Upgrade", "websocket")
        self.end_headers()
        while data := self.connection.recv(4096):
            self.connection.sendall(data.upper())
        self.close_connection = True


class Door:
    """Caddy on the rules, with the given switches."""

    def __init__(self, services: dict, secret: str | None = SECRET, **switches):
        self.port = free_port()
        args = {"listen": self.port, **services, **switches}
        text = " ".join(f"{k} = {json.dumps(v)};" for k, v in args.items())
        rules = subprocess.run(
            ["nix", "eval", "--impure", "--raw", "--expr", f"import {HERE}/_front-door-caddyfile.nix {{ {text} }}"],
            check=True, stdout=subprocess.PIPE, text=True,
        ).stdout  # fmt: skip
        self.dir = tempfile.TemporaryDirectory()
        config = Path(self.dir.name) / "Caddyfile"
        config.write_text(rules)
        env = {"HOME": self.dir.name, "PATH": os.environ["PATH"], **({} if secret is None else {"ORIGIN_SECRET": secret})}
        self.log = open(Path(self.dir.name) / "log", "w+")
        self.process = subprocess.Popen([caddy(), "run", "--adapter", "caddyfile", "--config", str(config)], env=env, stderr=self.log)
        for _ in range(100):
            try:
                return socket.create_connection(("127.0.0.1", self.port), 1).close()
            except OSError:
                time.sleep(0.05)
        raise RuntimeError(self.said())

    def said(self) -> str:
        self.log.seek(0)
        return self.log.read()

    def close(self):
        self.process.terminate()
        self.process.wait()
        self.log.close()
        self.dir.cleanup()

    def ask(self, path: str, headers: dict | None = None, method: str = "GET", body=None):
        c = HTTPConnection("127.0.0.1", self.port, timeout=10)
        c.request(method, path, body, headers or {})
        res = c.getresponse()
        res.data = res.read()
        c.close()
        return res

    def seen(self, path: str, headers: dict | None = None) -> dict:
        res = self.ask(path, headers)
        assert res.status == 200, (res.status, res.data)
        assert res.headers["X-Peckhamr-Origin"] == "1", "a service's answer is marked"
        return json.loads(res.data)

    def refused(self, path: str, headers: dict) -> str:
        s, head = self.socket(path, headers)
        s.close()
        return head.split()[1]

    def socket(self, path: str, headers: dict) -> tuple[socket.socket, str]:
        s = socket.create_connection(("127.0.0.1", self.port), 10)
        lines = {"Host": f"127.0.0.1:{self.port}", "Connection": "Upgrade", "Upgrade": "websocket", **headers}
        s.sendall((f"GET {path} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in lines.items()) + "\r\n").encode())
        head = b""
        while b"\r\n\r\n" not in head and (more := s.recv(1)):
            head += more
        return s, head.decode()


def caddy() -> str:
    if "CADDY" not in os.environ:
        out = subprocess.run(["nix", "build", "--no-link", "--print-out-paths", "--inputs-from", str(ROOT), "nixpkgs#caddy"], check=True, stdout=subprocess.PIPE, text=True)
        os.environ["CADDY"] = f"{out.stdout.split()[0]}/bin/caddy"
    return os.environ["CADDY"]


class FrontDoor(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.services = {name: Service(name) for name in ("site", "public", "magic", "courses")}
        ports = {name: s.server_port for name, s in cls.services.items()}
        cls.today = Door(ports)
        cls.apart = Door(ports, magicSignsIn=True, coursesApart=True)
        cls.all_magic = Door(ports, magicSignsIn=True, magicAuth=True)
        cls.no_secret = Door(ports, secret=None)
        cls.empty_secret = Door(ports, secret="")
        cls.nobody_home = Door({name: free_port() for name in ports}, magicSignsIn=True)
        cls.doors = [cls.today, cls.apart, cls.all_magic, cls.no_secret, cls.empty_secret, cls.nobody_home]

    @classmethod
    def tearDownClass(cls):
        for door in cls.doors:
            door.close()

    def test_each_address_goes_to_its_service(self):
        magic = ["/magic", "/magic/", "/magic/api/lobby?x=1", "/magic/api/authors"]
        auth = ["/magic/api/auth", "/magic/api/auth?action=me", "/magic/api/auth/callback"]
        courses = ["/courses", "/courses/api?q=a%2Fb"]
        rest = ["/", "/magical", "/coursesx", "/notes/?q=/magic", "/cosmonaut", "/studio/", "/studio/apiary", "/blog/writer/", "/notes/api?action=tree"]
        private = ["/cosmo/magic/x", "/cosmo", "/cosmo/k/abc", "/status/", "/api/auth?action=me", "/api/metrics/hit", "/studio/api?job=1", "/blog/write/"]
        for door, places in [
            (self.today, {"site": magic + auth + private, "public": courses + rest}),
            (self.apart, {"magic": magic, "courses": courses, "site": auth + private, "public": rest}),
            (self.all_magic, {"magic": magic + auth, "site": private, "public": courses + rest}),
        ]:
            for service, paths in places.items():
                for path in paths:
                    seen = door.seen(path)
                    self.assertEqual((seen["by"], seen["path"]), (service, path))

    def test_whoever_has_a_sign_in_or_a_key_gets_the_private_site(self):
        for headers in [{"Cookie": "a=b; peckhamr_session=x"}, {"Cookie": "peckhamr_session=x"}, {"Cookie": "magic_session=x; a=b"}, {"Authorization": "Bearer pk_x"}, {"X-Auth-Key": "pk_x"}, {"X-Notes-Sync-Key": "x"}]:
            self.assertEqual(self.today.seen("/notes/", {**EDGE, **headers})["by"], "site", headers)
        for cookie in ("a=b", "xpeckhamr_session=x", "magic_player=x; cosmo_door=tailnet"):
            self.assertEqual(self.today.seen("/notes/", {**EDGE, "Cookie": cookie})["by"], "public", cookie)

    def test_around_the_worker_leads_to_the_real_address(self):
        wrong = [{}, {"X-Origin-Auth": "guess"}, {"X-Origin-Auth": ""}, {"X-Origin-Auth": SECRET + "x"}, {"X-Origin-Auth": f"{SECRET},{SECRET}"}, {"X-Origin-Auth": "*"}]
        for door, path in [(self.today, "/a%20b/?q=1&r=%2F"), (self.apart, "/magic?x"), (self.apart, "/courses"), (self.today, "//evil.example/x")]:
            for auth in wrong:
                res = door.ask(path, {"Cf-Ray": "1-DTW", **auth})
                self.assertEqual((res.status, res.headers["Location"], res.data), (308, "https://peckhamr.com" + path, b""))
                self.assertIsNone(res.headers["X-Peckhamr-Origin"])
        self.assertEqual(self.today.ask("/x", {"Cf-Ray": "1"}, "POST", b"hi").status, 308)

    def test_without_a_secret_nobody_is_the_worker(self):
        for door in (self.no_secret, self.empty_secret):
            for auth in ({}, {"X-Origin-Auth": ""}, {"X-Origin-Auth": SECRET}):
                self.assertEqual(door.ask("/", {"Cf-Ray": "1-DTW", **auth}).status, 308)
            self.assertNotIn("x-peckhamr-via", door.seen("/", {"X-Origin-Auth": ""})["headers"])

    def test_the_worker_is_believed(self):
        for path, service in [("/", "public"), ("/cosmo", "site"), ("/magic", "magic"), ("/courses", "courses")]:
            seen = self.apart.seen(path, {**EDGE, **FORGED, "Cookie": "a=b", "X-Magic-Session": "t"})
            h = seen["headers"]
            self.assertEqual(seen["by"], service)
            self.assertEqual(h["x-peckhamr-via"], "edge")
            self.assertEqual(h["x-peckhamr-host"], "peckhamr.com")
            self.assertEqual(h["x-peckhamr-client-ip"], "203.0.113.7")
            self.assertEqual(h["x-peckhamr-cf"], EDGE["X-Peckhamr-Cf"])
            self.assertEqual((h["x-forwarded-proto"], h["x-forwarded-host"], h["x-forwarded-for"]), ("https", "peckhamr.com", "203.0.113.7"))
            self.assertEqual((h["cookie"], h["x-magic-session"], h["cf-ray"]), ("a=b", "t", "1-DTW"))
            # Headers that would name a player are dropped even from there: a visitor may have sent them.
            self.assertNotIn("x-peckhamr-user", h)
            self.assertNotIn("x-magic-proxy-secret", h)
            # The site needs the secret, to see for itself. Nobody else gets it.
            self.assertEqual(h.get("x-origin-auth"), SECRET if service == "site" else None)

    def test_programs_here_cannot_forge(self):
        forged = {**EDGE, **FORGED, "X-Origin-Auth": "guess", "X-Forwarded-For": "8.8.8.8", "X-Forwarded-Host": "peckhamr.com"}
        del forged["Cf-Ray"]
        for path in ("/", "/cosmo", "/magic", "/courses"):
            for headers in ({}, forged):
                h = self.apart.seen(path, headers)["headers"]
                for name in ("x-peckhamr-via", "x-peckhamr-cf", "x-peckhamr-user", "x-magic-proxy-secret", "x-origin-auth"):
                    self.assertNotIn(name, h)
                here = f"127.0.0.1:{self.apart.port}"
                self.assertEqual((h["host"], h["x-peckhamr-host"], h["x-forwarded-host"]), (here, here, here))
                self.assertEqual((h["x-peckhamr-client-ip"], h["x-forwarded-for"]), ("127.0.0.1", "127.0.0.1"))
                self.assertEqual(h["x-forwarded-proto"], "https")  # what the site assumes when nobody says

    def test_only_answers_from_a_service_are_marked(self):
        res = self.today.ask("/broken", EDGE)
        self.assertEqual((res.status, res.headers["X-Peckhamr-Origin"]), (503, "1"))
        for path in ("/", "/magic"):
            res = self.nobody_home.ask(path, {**EDGE, "X-Auth-Key": "pk_secret", "Cookie": "session"})
            self.assertEqual((res.status, res.headers["X-Peckhamr-Origin"]), (502, None))
        log = self.nobody_home.said()
        self.assertIn("connection refused", log)
        for private in (SECRET, "pk_secret", "session", "203.0.113.7"):
            self.assertNotIn(private, log)

    def test_streams_arrive_as_they_are_sent(self):
        for kind in ("application/x-ndjson", "text/event-stream"):
            for path in ("/stream", "/magic/stream"):
                service = self.services["magic" if "magic" in path else "public"]
                service.go_on.clear()
                c = HTTPConnection("127.0.0.1", self.apart.port, timeout=5)
                c.request("GET", path, headers={**EDGE, "Accept": kind, "Accept-Encoding": "gzip"})
                res = c.getresponse()
                self.assertEqual((res.headers["Content-Type"], res.readline()), (kind, b"first\n"))
                service.go_on.set()
                self.assertEqual(res.read(), b"second\n")
                c.close()

    def test_a_visitor_who_leaves_a_stream_is_gone(self):
        site = self.services["public"]
        site.go_on.clear()
        site.left.clear()
        c = HTTPConnection("127.0.0.1", self.today.port, timeout=5)
        c.request("GET", "/stream", headers={"Accept": "application/x-ndjson"})
        res = c.getresponse()
        res.readline()
        res.close()
        c.close()
        self.assertTrue(site.left.wait(5))

    def test_sockets(self):
        home = {"Origin": "https://peckhamr.com"}
        for door, service in ((self.today, "site"), (self.apart, "magic")):
            for headers in ({}, {**EDGE, **FORGED, **home}, {"Origin": f"http://127.0.0.1:{door.port}"}):
                s, head = door.socket("/magic/ws?code=AB&token=t", headers)
                self.assertTrue(head.startswith("HTTP/1.1 101"), head)
                s.sendall(b"hello")
                self.assertEqual(s.recv(100), b"HELLO")
                s.close()
                got = self.services[service].sockets[-1]
                self.assertEqual(got["path"], "/magic/ws?code=AB&token=t")
                self.assertNotIn("x-peckhamr-user", got["headers"])
                self.assertEqual(got["headers"].get("x-peckhamr-via"), "edge" if "Cf-Ray" in headers else None)
            self.assertEqual(door.refused("/magic/ws", {"Cf-Ray": "1"}), "308")
        # From a page of someone else's. Behind the site, the site refuses those.
        for headers in ({**EDGE, "Origin": "https://evil.example"}, {"Origin": "https://peckhamr.com"}, {**EDGE, "Origin": "null"}):
            self.assertEqual(self.apart.refused("/magic/ws", headers), "403")

    def test_what_has_no_type_does_not_become_a_page(self):
        for status, kind in (("200", "text/plain; charset=utf-8"), ("404", "text/plain; charset=utf-8"), ("304", None)):
            res = self.today.ask("/untyped", {"Status": status})
            self.assertEqual((res.status, res.headers["Content-Type"]), (int(status), kind))

    def test_part_of_a_file(self):
        res = self.today.ask("/file", {**EDGE, "Range": "bytes=300-99999"})
        self.assertEqual((res.status, res.headers["Content-Range"]), (206, f"bytes 300-99999/{len(FILE)}"))
        self.assertEqual(res.data, FILE[300:100000])

    def test_a_big_upload_from_the_runner(self):
        """FRONT_DOOR_UPLOAD_MB=5120 for the runner's limit."""
        size, part = int(os.environ.get("FRONT_DOOR_UPLOAD_MB", "200")), os.urandom(1 << 20)
        digest = hashlib.sha256()
        for _ in range(size):
            digest.update(part)
        res = self.today.ask("/cosmo/api?action=runner_output", {"Content-Type": "application/octet-stream", "Content-Length": str(size << 20)}, "PUT", (part for _ in range(size)))
        self.assertEqual((res.status, res.data.decode()), (200, digest.hexdigest()))
        with open(f"/proc/{self.today.process.pid}/status") as f:
            peak = next(int(line.split()[1]) for line in f if line.startswith("VmHWM"))
        self.assertLess(peak, 200_000, "it passes through, and isn't kept in memory")

    def test_a_restart_does_not_wait_for_open_sockets(self):
        door = Door({name: s.server_port for name, s in self.services.items()})
        s, _ = door.socket("/magic/ws", {})
        began = time.time()
        door.close()
        self.assertLess(time.time() - began, 8)
        s.close()


if __name__ == "__main__":
    unittest.main()
