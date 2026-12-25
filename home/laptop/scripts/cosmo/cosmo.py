#!/usr/bin/env python3
"""cosmo: manage files in Cosmo Drive (peckhamr.com/cosmo) from the terminal.

Paths are folder paths from the top of My Drive, like `Homelab/todo.md`
(case-insensitive). Anything that takes a file path also takes a file id (`fil_...`).

  cosmo ls [PATH] [-l]            list a folder (default: My Drive)
  cosmo tree [PATH]               folders and files below PATH
  cosmo find QUERY                search names, and what files say: every page, slide and recording
  cosmo grep [-i] PATTERN [PATH]  regex search inside text files (md, txt, json...) below PATH
  cosmo cat PATH                  print a file
  cosmo get PATH [DEST]           download a file (DEST: file or folder, default: here)
  cosmo put LOCAL [PATH] [--new]  upload; an existing file of that name is updated in place
  cosmo write PATH [--new]        like put, contents from stdin
  cosmo edit PATH                 open in $EDITOR, upload if changed
  cosmo patch PATH [OLD NEW]      replace text in a file in place: each OLD must occur exactly
                                  once, or nothing is written. Several pairs: JSON on stdin,
                                  [{"old": "...", "new": "..."}, ...]
  cosmo mkdir PATH                create a folder (and missing parents)
  cosmo mv SRC DST                rename and/or move a file or folder
  cosmo rm PATH...                move to Trash (restorable; never deletes forever)
  cosmo restore ID                bring a file or folder back from Trash
  cosmo trash                     list the Trash
  cosmo info PATH                 id, size, dates, share link of a file or folder
  cosmo clip                      print the clipboard shared with the phone
  cosmo clip send [TEXT]          put this machine's clipboard (or TEXT) there
  cosmo clip watch                copy what the phone sends to this machine's clipboard, as it comes
  cosmo lectures [get] [WORD]     new lecture recordings and slides from Canvas (cosmo lectures -h)
  cosmo api METHOD PATH [JSON]    call any peckhamr.com endpoint with the owner key, e.g.
                                  cosmo api GET '/api/auth?action=me&include_devices=1'
                                  (tokens, secrets and keys in the answer are hidden)

Global: --json (machine-readable output where it makes sense).
Auth: $COSMO_KEY, else /run/secrets/cosmo-key (sops). API: $COSMO_API.
"""

from __future__ import annotations

import json
import mimetypes
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

API = os.environ.get("COSMO_API", "https://peckhamr.com/cosmo/api")
SITE = API.rsplit("/cosmo/", 1)[0]
KEY_FILE = Path("/run/secrets/cosmo-key")
JSON_OUT = False

mimetypes.add_type("text/markdown", ".md")
mimetypes.add_type("text/plain", ".txt")


class CosmoError(Exception):
    pass


def auth_key() -> str:
    key = os.environ.get("COSMO_KEY", "").strip()
    if not key and KEY_FILE.exists():
        key = KEY_FILE.read_text().strip()
    if not key:
        raise CosmoError(f"no key: set COSMO_KEY, or put it in {KEY_FILE}")
    return key


def request(method: str, params: dict | None = None, body: bytes | None = None, headers: dict | None = None, raw: bool = False, api: str = API):
    url = api + ("?" + urllib.parse.urlencode(params) if params else "")
    # Origin: SvelteKit's CSRF check refuses script POSTs without it.
    h = {"X-Auth-Key": auth_key(), "Origin": SITE, "User-Agent": "cosmo-cli/1"}
    h.update(headers or {})
    req = urllib.request.Request(url, data=body, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            data = r.read()
    except urllib.error.HTTPError as e:
        detail = e.read().decode(errors="replace")[:300]
        try:
            detail = json.loads(detail).get("error", detail)
        except ValueError:
            pass
        raise CosmoError(f"HTTP {e.code}: {detail}") from None
    except urllib.error.URLError as e:
        raise CosmoError(f"can't reach {API}: {e.reason}") from None
    if raw:
        return data
    out = json.loads(data)
    if not out.get("ok", True):
        raise CosmoError(out.get("error", "request failed"))
    return out


def post_json(payload: dict) -> dict:
    return request("POST", body=json.dumps(payload).encode(), headers={"Content-Type": "application/json"})


# ---------- path resolution ----------

class Drive:
    def __init__(self) -> None:
        root = request("GET", {"action": "list"})
        self.folders = {f["id"]: f for f in root.get("all_folders", [])}
        self._files: dict[str, list[dict]] = {}

    def folder_path(self, fid: str) -> str:
        parts = []
        seen = set()
        while fid and fid in self.folders and fid not in seen:
            seen.add(fid)
            parts.append(self.folders[fid]["name"])
            fid = self.folders[fid].get("parent_id") or ""
        return "/".join(reversed(parts))

    def children(self, parent: str) -> list[dict]:
        return [f for f in self.folders.values() if (f.get("parent_id") or "") == parent]

    def files(self, folder_id: str) -> list[dict]:
        if folder_id not in self._files:
            self._files[folder_id] = request("GET", {"action": "list", "folder_id": folder_id, "sort": "name"}).get("files", [])
        return self._files[folder_id]

    @staticmethod
    def _pick(items: list[dict], name: str) -> dict | None:
        exact = [i for i in items if i["name"] == name]
        if exact:
            return exact[0]
        loose = [i for i in items if i["name"].lower() == name.lower()]
        return loose[0] if loose else None

    def find_folder(self, path: str) -> str | None:
        """Folder id for PATH ('' = My Drive), or None."""
        fid = ""
        for part in [p for p in path.strip("/").split("/") if p]:
            hit = self._pick(self.children(fid), part)
            if not hit:
                return None
            fid = hit["id"]
        return fid

    def resolve(self, path: str) -> tuple[str, dict]:
        """('folder'|'file', record) for PATH or an id."""
        p = path.strip()
        if p.startswith("fld_") and p in self.folders:
            return "folder", self.folders[p]
        if p.startswith("fil_"):
            return "file", self.file_by_id(p)
        if p.strip("/") == "":
            return "folder", {"id": "", "name": "My Drive", "parent_id": ""}
        fid = self.find_folder(p)
        if fid is not None:
            return "folder", self.folders[fid]
        parent, _, name = p.strip("/").rpartition("/")
        pid = self.find_folder(parent)
        if pid is None:
            raise CosmoError(f"no folder: {parent}")
        hit = self._pick(self.files(pid), name)
        if not hit:
            raise CosmoError(f"not found: {p}")
        return "file", hit

    def file_by_id(self, fid: str) -> dict:
        for f in request("GET", {"action": "list", "q": fid}).get("files", []):
            if f["id"] == fid:
                return f
        # search doesn't match ids; scan known folders
        for folder in [""] + list(self.folders):
            for f in self.files(folder):
                if f["id"] == fid:
                    return f
        raise CosmoError(f"no file with id {fid}")

    def mkdir(self, path: str) -> str:
        fid = ""
        for part in [p for p in path.strip("/").split("/") if p]:
            hit = self._pick(self.children(fid), part)
            if hit:
                fid = hit["id"]
                continue
            out = post_json({"action": "create_folder", "name": part, "parent_id": fid})
            new_id = out.get("id") or out.get("folder", {}).get("id")
            if not new_id:
                raise CosmoError(f"create_folder returned no id: {out}")
            self.folders[new_id] = {"id": new_id, "name": part, "parent_id": fid}
            fid = new_id
        return fid


# ---------- output helpers ----------

def human(n: int) -> str:
    size = float(n)
    for unit in ("B", "K", "M", "G"):
        if size < 1024 or unit == "G":
            return f"{size:.0f}{unit}" if unit == "B" else f"{size:.1f}{unit}"
        size /= 1024
    return str(n)


def when(ms) -> str:
    return time.strftime("%Y-%m-%d %H:%M", time.localtime(int(ms or 0) / 1000)) if ms else ""


def emit(obj) -> None:
    print(json.dumps(obj, indent=2))


# ---------- commands ----------

def cmd_ls(args: list[str]) -> None:
    long = "-l" in args
    args = [a for a in args if a != "-l"]
    d = Drive()
    kind, rec = d.resolve(args[0] if args else "")
    if kind == "file":
        return cmd_info(args)
    folders = sorted(d.children(rec["id"]), key=lambda f: f["name"].lower())
    files = d.files(rec["id"])
    if JSON_OUT:
        return emit({"folder": rec, "folders": folders, "files": files})
    for f in folders:
        print(f"{f['name']}/" + (f"\t{f['id']}" if long else ""))
    for f in files:
        if long:
            print(f"{f['name']}\t{human(f.get('size_bytes', 0))}\t{when(f.get('updated_at'))}\t{f['id']}")
        else:
            print(f["name"])


def cmd_tree(args: list[str]) -> None:
    d = Drive()
    kind, rec = d.resolve(args[0] if args else "")
    if kind != "folder":
        raise CosmoError("tree needs a folder")

    def walk(fid: str, indent: str) -> None:
        for f in sorted(d.children(fid), key=lambda x: x["name"].lower()):
            print(f"{indent}{f['name']}/")
            walk(f["id"], indent + "  ")
        for f in d.files(fid):
            print(f"{indent}{f['name']}  ({human(f.get('size_bytes', 0))})")

    print((d.folder_path(rec["id"]) or "My Drive") + "/")
    walk(rec["id"], "  ")


def cmd_find(args: list[str]) -> None:
    if not args:
        raise CosmoError("usage: cosmo find QUERY")
    d = Drive()
    out = request("GET", {"action": "list", "q": " ".join(args)})
    if JSON_OUT:
        return emit({"folders": out.get("folders", []), "files": out.get("files", [])})
    for f in out.get("folders", []):
        print(f"{d.folder_path(f['id'])}/\t{f['id']}")
    for f in out.get("files", []):
        path = "/".join(p for p in (d.folder_path(f.get("folder_id") or ""), f["name"]) if p)
        line = f"{path}\t{human(f.get('size_bytes', 0))}\t{when(f.get('updated_at'))}\t{f['id']}"
        snippet = (f.get("match_snippet") or "").replace("\n", " ").strip()
        place = f"{f['match_place']}: " if f.get("match_place") else ""
        print(line + (f"\n    {place}{snippet}" if snippet else ""))


TEXT_EXT = (".md", ".txt", ".json", ".csv", ".tex", ".py", ".ts", ".js", ".yaml", ".yml", ".toml", ".nix", ".sh", ".html", ".css", ".svg", ".xml")


def cmd_grep(args: list[str]) -> None:
    ignore_case = "-i" in args
    args = [a for a in args if a != "-i"]
    if not args:
        raise CosmoError("usage: cosmo grep [-i] PATTERN [PATH]")
    import re

    pattern = re.compile(args[0], re.IGNORECASE if ignore_case else 0)
    d = Drive()
    kind, rec = d.resolve(args[1] if len(args) > 1 else "")
    targets: list[tuple[str, dict]] = []
    if kind == "file":
        targets.append((d.folder_path(rec.get("folder_id") or ""), rec))
    else:
        stack = [rec["id"]]
        while stack:
            fid = stack.pop()
            stack.extend(f["id"] for f in d.children(fid))
            targets.extend((d.folder_path(fid), f) for f in d.files(fid))
    hits = 0
    for folder, f in targets:
        mime = f.get("mime_type") or ""
        if not (mime.startswith("text/") or f["name"].lower().endswith(TEXT_EXT)) or f.get("size_bytes", 0) > 5_000_000:
            continue
        path = "/".join(p for p in (folder, f["name"]) if p)
        for n, line in enumerate(download(f).decode("utf-8", errors="replace").splitlines(), 1):
            if pattern.search(line):
                hits += 1
                print(f"{path}:{n}: {line.strip()[:200]}")
    if not hits:
        sys.exit(1)


def download(rec: dict) -> bytes:
    return request("GET", {"action": "download", "id": rec["id"]}, raw=True)


def cmd_cat(args: list[str]) -> None:
    if not args:
        raise CosmoError("usage: cosmo cat PATH")
    d = Drive()
    for p in args:
        kind, rec = d.resolve(p)
        if kind != "file":
            raise CosmoError(f"{p} is a folder")
        sys.stdout.buffer.write(download(rec))
    sys.stdout.flush()


def cmd_get(args: list[str]) -> None:
    if not args:
        raise CosmoError("usage: cosmo get PATH [DEST]")
    d = Drive()
    kind, rec = d.resolve(args[0])
    if kind != "file":
        raise CosmoError(f"{args[0]} is a folder")
    dest = Path(args[1]) if len(args) > 1 else Path(".")
    if dest.is_dir():
        dest = dest / rec["name"]
    dest.write_bytes(download(rec))
    print(f"{dest} ({human(dest.stat().st_size)})")


def upload(d: Drive, data: bytes, target: str, local_name: str | None, new: bool) -> dict:
    """Upload DATA to TARGET (a folder path, or a full file path). Updates in place unless NEW."""
    target = target.strip()
    folder_id = d.find_folder(target) if target.strip("/") else ""
    if target.endswith("/") or folder_id is not None:
        if not local_name:
            raise CosmoError("give a full file path (FOLDER/NAME)")
        folder_path, name = target.strip("/"), local_name
    else:
        folder_path, _, name = target.strip("/").rpartition("/")
    folder_id = d.mkdir(folder_path) if folder_path else ""
    mime = mimetypes.guess_type(name)[0] or "application/octet-stream"
    if mime == "application/json":
        mime = "application/octet-stream"  # the site takes a JSON body for a command, not a file
    headers = {
        "Content-Type": mime,
        "X-Filename": urllib.parse.quote(name),
        "X-Folder-Id": folder_id,
        "X-Source-Device": "cosmo-cli",
    }
    existing = None if new else d._pick(d.files(folder_id), name)
    if existing:
        headers["X-Replace-Id"] = existing["id"]
    out = request("POST", body=data, headers=headers)
    if existing and not out.get("replaced"):
        # Older site without X-Replace-Id: it made a new file, so trash the old one.
        post_json({"action": "trash", "target_type": "file", "id": existing["id"]})
        out["replaced_by_new_id"] = True
    out["path"] = "/".join(p for p in (d.folder_path(folder_id), name) if p)
    return out


def report_upload(out: dict) -> None:
    if JSON_OUT:
        return emit(out)
    verb = "updated" if out.get("replaced") or out.get("replaced_by_new_id") else "created"
    print(f"{verb} {out['path']} ({human(out.get('size_bytes', 0))}) {out.get('id')}")


def cmd_put(args: list[str]) -> None:
    new = "--new" in args
    args = [a for a in args if a != "--new"]
    if not args:
        raise CosmoError("usage: cosmo put LOCAL [PATH] [--new]")
    local = Path(args[0])
    if not local.is_file():
        raise CosmoError(f"no such file: {local}")
    d = Drive()
    report_upload(upload(d, local.read_bytes(), args[1] if len(args) > 1 else "", local.name, new))


def cmd_write(args: list[str]) -> None:
    new = "--new" in args
    args = [a for a in args if a != "--new"]
    if not args or args[0].endswith("/"):
        raise CosmoError("usage: cosmo write FOLDER/NAME [--new]  (contents on stdin)")
    d = Drive()
    report_upload(upload(d, sys.stdin.buffer.read(), args[0], None, new))


def cmd_edit(args: list[str]) -> None:
    if not args:
        raise CosmoError("usage: cosmo edit PATH")
    d = Drive()
    kind, rec = d.resolve(args[0])
    if kind != "file":
        raise CosmoError(f"{args[0]} is a folder")
    before = download(rec)
    with tempfile.TemporaryDirectory() as tmp:
        f = Path(tmp) / rec["name"]
        f.write_bytes(before)
        subprocess.run([os.environ.get("EDITOR", "nano"), str(f)], check=True)
        after = f.read_bytes()
    if after == before:
        print("no changes")
        return
    path = "/".join(p for p in (d.folder_path(rec.get("folder_id") or ""), rec["name"]) if p)
    report_upload(upload(d, after, path, None, False))


def apply_replacements(text: str, pairs: list[dict]) -> str:
    """Each pair's OLD must occur exactly once in TEXT; they apply in order. Raises otherwise."""
    for i, pair in enumerate(pairs, 1):
        old, new = pair.get("old"), pair.get("new")
        if not isinstance(old, str) or not isinstance(new, str) or not old:
            raise CosmoError(f"replacement {i}: needs a non-empty \"old\" and a \"new\"")
        n = text.count(old)
        if n != 1:
            raise CosmoError(f"replacement {i}: the text to replace occurs {n} times, not once: {old[:60]!r}")
        text = text.replace(old, new, 1)
    return text


def cmd_patch(args: list[str]) -> None:
    if len(args) == 3:
        pairs = [{"old": args[1], "new": args[2]}]
    elif len(args) == 1:
        pairs = json.loads(sys.stdin.read())
        if isinstance(pairs, dict):
            pairs = [pairs]
    else:
        raise CosmoError("usage: cosmo patch PATH OLD NEW, or cosmo patch PATH < pairs.json")
    d = Drive()
    kind, rec = d.resolve(args[0])
    if kind != "file":
        raise CosmoError(f"{args[0]} is a folder")
    before = download(rec).decode("utf-8")
    after = apply_replacements(before, pairs)
    if after == before:
        print("no changes")
        return
    path = "/".join(p for p in (d.folder_path(rec.get("folder_id") or ""), rec["name"]) if p)
    report_upload(upload(d, after.encode("utf-8"), path, None, False))


HIDDEN = {"token", "token_hash", "secret", "poll_secret", "issued_session_token", "p256dh", "auth", "endpoint", "code", "key", "value", "session_token"}


def hide_secrets(obj):
    if isinstance(obj, dict):
        return {k: ("(hidden)" if k in HIDDEN and isinstance(v, str) and v else hide_secrets(v)) for k, v in obj.items()}
    if isinstance(obj, list):
        return [hide_secrets(v) for v in obj]
    return obj


def cmd_api(args: list[str]) -> None:
    if len(args) not in (2, 3) or args[0].upper() not in ("GET", "POST", "PUT", "DELETE"):
        raise CosmoError("usage: cosmo api METHOD PATH [JSON]")
    method, path = args[0].upper(), args[1] if args[1].startswith("/") else "/" + args[1]
    h = {"X-Auth-Key": auth_key(), "Origin": SITE, "User-Agent": "cosmo-cli/1"}
    body = None
    if len(args) == 3:
        body = json.dumps(json.loads(args[2])).encode()
        h["Content-Type"] = "application/json"
    req = urllib.request.Request(SITE + path, data=body, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            data = r.read()
    except urllib.error.HTTPError as e:
        data = e.read()
        print(f"HTTP {e.code}", file=sys.stderr)
    try:
        print(json.dumps(hide_secrets(json.loads(data)), indent=2, ensure_ascii=False))
    except ValueError:
        sys.stdout.write(data.decode(errors="replace")[:2000])


def cmd_mkdir(args: list[str]) -> None:
    if not args:
        raise CosmoError("usage: cosmo mkdir PATH")
    d = Drive()
    for p in args:
        print(f"{p.strip('/')}/ {d.mkdir(p)}")


def cmd_mv(args: list[str]) -> None:
    if len(args) != 2:
        raise CosmoError("usage: cosmo mv SRC DST")
    d = Drive()
    kind, rec = d.resolve(args[0])
    dst = args[1]
    dst_folder = d.find_folder(dst) if dst.strip("/") else ""
    if dst.endswith("/") or dst_folder is not None:
        target_folder, new_name = (dst_folder if dst_folder is not None else d.mkdir(dst)), rec["name"]
    else:
        parent, _, new_name = dst.strip("/").rpartition("/")
        target_folder = d.mkdir(parent) if parent else ""
    current_parent = rec.get("parent_id" if kind == "folder" else "folder_id") or ""
    if target_folder != current_parent:
        post_json({"action": "move", "target_type": kind, "id": rec["id"], "target_folder_id": target_folder})
    if new_name != rec["name"]:
        post_json({"action": "rename", "target_type": kind, "id": rec["id"], "name": new_name})
    print(f"{args[0]} -> {'/'.join(p for p in (d.folder_path(target_folder), new_name) if p)}")


def cmd_rm(args: list[str]) -> None:
    if not args:
        raise CosmoError("usage: cosmo rm PATH...")
    d = Drive()
    for p in args:
        kind, rec = d.resolve(p)
        if kind == "folder" and not rec["id"]:
            raise CosmoError("refusing to trash My Drive")
        post_json({"action": "trash", "target_type": kind, "id": rec["id"]})
        print(f"trashed {p} ({rec['id']}); undo: cosmo restore {rec['id']}")


def cmd_restore(args: list[str]) -> None:
    if not args:
        raise CosmoError("usage: cosmo restore ID")
    for i in args:
        kind = "folder" if i.startswith("fld_") else "file"
        post_json({"action": "restore", "target_type": kind, "id": i})
        print(f"restored {i}")


def cmd_trash(args: list[str]) -> None:
    out = request("GET", {"action": "list", "view": "trash"})
    if JSON_OUT:
        return emit({"folders": out.get("folders", []), "files": out.get("files", [])})
    for f in out.get("folders", []):
        print(f"{f['name']}/\ttrashed {when(f.get('trashed_at'))}\t{f['id']}")
    for f in out.get("files", []):
        print(f"{f['name']}\t{human(f.get('size_bytes', 0))}\ttrashed {when(f.get('trashed_at'))}\t{f['id']}")


def cmd_info(args: list[str]) -> None:
    if not args:
        raise CosmoError("usage: cosmo info PATH")
    d = Drive()
    kind, rec = d.resolve(args[0])
    parent = rec.get("parent_id" if kind == "folder" else "folder_id") or ""
    path = "/".join(p for p in (d.folder_path(parent), rec["name"]) if p)
    info = {"type": kind, "path": path + ("/" if kind == "folder" else ""), **rec}
    if rec.get("share_token"):
        info["share_url"] = f"{SITE}/cosmo/k/{rec['share_token']}"
    if JSON_OUT:
        return emit(info)
    for k in ("type", "path", "id", "mime_type", "size_bytes", "description", "share_url"):
        if info.get(k) not in (None, ""):
            print(f"{k:12} {human(info[k]) if k == 'size_bytes' else info[k]}")
    for k in ("created_at", "updated_at"):
        if info.get(k):
            print(f"{k:12} {when(info[k])}")


def cmd_clip(args: list[str]) -> None:
    if not args:
        return print(request("GET", {"action": "clipboard"})["text"])
    if args[0] == "send":
        text = " ".join(args[1:]) or subprocess.run(["wl-paste", "--no-newline", "--type", "text"], capture_output=True, text=True).stdout
        if not text:
            raise CosmoError("the clipboard has no text")
        post_json({"action": "clipboard", "text": text, "source": "laptop"})
        return print(f"sent {len(text)} characters")
    if args[0] != "watch":
        raise CosmoError("usage: cosmo clip [send [TEXT] | watch]")
    since = request("GET", {"action": "clipboard"})["updated_at"]  # only what comes from now on
    wait = 5
    while True:
        try:
            # The site answers when something new is there, or after most of a minute.
            got = request("GET", {"action": "clipboard", "since": since})
            wait = 5
        except CosmoError as e:
            print(f"cosmo: {e}; again in {wait}s", file=sys.stderr, flush=True)
            time.sleep(wait)
            wait = min(wait * 2, 120)
            continue
        if got["updated_at"] > since:
            since = got["updated_at"]
            if got["source"] != "laptop" and got["text"]:
                subprocess.run(["wl-copy", "--type", "text/plain"], input=got["text"], text=True)
                subprocess.run(["notify-send", "Cosmo", "Copied text from your phone"], check=False)


def cmd_lectures(args: list[str]) -> None:
    import lectures

    def tell(said: dict) -> None:
        try:
            request("POST", body=json.dumps({"action": "lectures_seen", **said}).encode(), headers={"Content-Type": "application/json"}, api=f"{SITE}/notes/api")
        except CosmoError as e:
            print(f"couldn't tell the site: {e}", file=sys.stderr)

    raise SystemExit(lectures.main(args, tell))


COMMANDS = {
    "ls": cmd_ls, "tree": cmd_tree, "find": cmd_find, "grep": cmd_grep, "cat": cmd_cat, "get": cmd_get,
    "put": cmd_put, "write": cmd_write, "edit": cmd_edit, "mkdir": cmd_mkdir, "mv": cmd_mv,
    "rm": cmd_rm, "restore": cmd_restore, "trash": cmd_trash, "info": cmd_info,
    "clip": cmd_clip, "lectures": cmd_lectures, "patch": cmd_patch, "api": cmd_api,
}


def main(argv: list[str]) -> int:
    global JSON_OUT
    if "--json" in argv:
        JSON_OUT = True
        argv = [a for a in argv if a != "--json"]
    if not argv or argv[0] in ("-h", "--help", "help") or argv[0] not in COMMANDS:
        print(__doc__.strip())
        return 0 if not argv or argv[0] in ("-h", "--help", "help") else 2
    try:
        COMMANDS[argv[0]](argv[1:])
    except CosmoError as e:
        print(f"cosmo: {e}", file=sys.stderr)
        return 1
    except BrokenPipeError:
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
