"""Keep Open WebUI's `vault` knowledge base in step with the vault.

Run every 15 minutes by vault-search.service on the rig. Indexes the Markdown notes under classes/,
backpack/ and career/ (never archive/). In a chat, `#vault` lets the model search them.

Only changed notes are uploaded again: vault_kb.json in the service's home has their hashes and Open
WebUI file ids. Sign-in uses the identity header Tailscale Serve adds for browsers; Open WebUI only
listens on localhost, so only programs on the rig can do this.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path
from typing import Any, Dict, Optional

VAULT = Path(os.environ.get("AUTO_VAULT_ROOT", "/srv/vault"))
FOLDERS = ("classes", "backpack", "career")
WEBUI = os.environ.get("OPEN_WEBUI_URL", "http://127.0.0.1:8080")
KB_NAME = "vault"
KB_DESCRIPTION = "Obsidian vault: class notes, course planning (backpack) and career documents."
STATE = Path.home() / "vault_kb.json"
MIN_CHARS = 40  # skip empty stubs
FORMAT = 2  # bump when clean_note() changes: the knowledge base is rebuilt once

TRANSCRIPT_RE = re.compile(r"(?m)^> \[!\w+\][-+]? [^\n]*Transcript[^\n]*\n(?:>[^\n]*\n?)*")


def clean_note(text: str) -> str:
    """What gets indexed: the note without verbatim transcripts (AGENTS.md: ignore them by
    default), image embeds and empty quote lines, which only add noise to search."""
    text = TRANSCRIPT_RE.sub("", text)
    text = re.sub(r"!\[\[[^\]]*\]\]", "", text)
    text = re.sub(r"(?m)^>\s*$\n?", "", text)
    return re.sub(r"\n{3,}", "\n\n", text).strip() + "\n"


def tailnet_login() -> str:
    out = subprocess.run(["tailscale", "status", "--json"], capture_output=True, text=True, check=True).stdout
    st = json.loads(out)
    uid = str(st["Self"]["UserID"])
    return st["User"][uid]["LoginName"]


class WebUI:
    def __init__(self) -> None:
        self.token = ""

    def call(self, method: str, path: str, body: Any = None, *, raw: Optional[bytes] = None,
             ctype: str = "application/json", headers: Optional[Dict[str, str]] = None,
             timeout: float = 600) -> Any:
        data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
        h = {"Content-Type": ctype, **(headers or {})}
        if self.token:
            h["Authorization"] = f"Bearer {self.token}"
        req = urllib.request.Request(f"{WEBUI}{path}", data=data, headers=h, method=method)
        with urllib.request.urlopen(req, timeout=timeout) as r:
            txt = r.read().decode()
        return json.loads(txt) if txt else None

    def signin(self) -> None:
        login = tailnet_login()
        res = self.call("POST", "/api/v1/auths/signin", {"email": login, "password": ""},
                        headers={"Tailscale-User-Login": login, "Tailscale-User-Name": login.split("@")[0]})
        self.token = res["token"]

    def knowledge_id(self) -> str:
        res = self.call("GET", "/api/v1/knowledge/")
        items = res.get("items", res) if isinstance(res, dict) else res
        for kb in items or []:
            if kb.get("name") == KB_NAME:
                return kb["id"]
        kb = self.call("POST", "/api/v1/knowledge/create", {"name": KB_NAME, "description": KB_DESCRIPTION})
        return kb["id"]

    def upload(self, name: str, content: bytes) -> str:
        boundary = uuid.uuid4().hex
        body = (
            f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{name}\"\r\n"
            f"Content-Type: text/markdown\r\n\r\n"
        ).encode() + content + f"\r\n--{boundary}--\r\n".encode()
        res = self.call("POST", "/api/v1/files/?process=true&process_in_background=false", raw=body,
                        ctype=f"multipart/form-data; boundary={boundary}")
        return res["id"]

    def add(self, kb: str, file_id: str) -> None:
        self.call("POST", f"/api/v1/knowledge/{kb}/file/add", {"file_id": file_id})

    def remove(self, kb: str, file_id: str) -> None:
        try:
            self.call("POST", f"/api/v1/knowledge/{kb}/file/remove", {"file_id": file_id})
        except urllib.error.HTTPError:
            pass  # already gone
        try:
            self.call("DELETE", f"/api/v1/files/{file_id}")
        except urllib.error.HTTPError:
            pass


def main() -> int:
    api = WebUI()
    for attempt in range(10):
        try:
            api.signin()
            break
        except (urllib.error.URLError, ConnectionError) as e:
            if attempt == 9:
                print(f"[vault-kb] Open WebUI not reachable at {WEBUI}: {e}")
                return 0  # not an error worth failing the timer over
            time.sleep(6)
    kb = api.knowledge_id()

    state: Dict[str, Any] = {}
    if STATE.exists():
        try:
            state = json.loads(STATE.read_text())
        except Exception:
            state = {}
    if state.get("kb") != kb or state.get("format") != FORMAT:
        # knowledge base recreated, or notes are indexed differently now: start over
        if state.get("kb") == kb:
            api.call("POST", f"/api/v1/knowledge/{kb}/reset", {})
        state = {"kb": kb, "format": FORMAT, "files": {}}
    files: Dict[str, Dict[str, str]] = state.setdefault("files", {})

    current: Dict[str, Path] = {}
    for folder in FOLDERS:
        for p in sorted((VAULT / folder).rglob("*.md")):
            if any(part.startswith(".") for part in p.relative_to(VAULT).parts):
                continue
            current[str(p.relative_to(VAULT))] = p

    added = updated = removed = failed = 0
    for rel in sorted(set(files) - set(current)):
        api.remove(kb, files.pop(rel)["id"])
        removed += 1

    for rel, p in current.items():
        content = clean_note(p.read_text(encoding="utf-8", errors="replace")).encode()
        if len(content.strip()) < MIN_CHARS:
            continue
        digest = hashlib.sha256(content).hexdigest()
        old = files.get(rel)
        if old and old.get("sha") == digest:
            continue
        # The path goes in the text too, so answers can cite which note they came from.
        doc = f"Vault note: {rel}\n\n".encode() + content
        try:
            fid = api.upload(rel.replace("/", " - "), doc)
            api.add(kb, fid)
        except urllib.error.HTTPError as e:
            print(f"[vault-kb] {rel}: HTTP {e.code} {e.read().decode(errors='ignore')[:200]}")
            failed += 1
            continue
        if old:
            api.remove(kb, old["id"])
            updated += 1
        else:
            added += 1
        files[rel] = {"sha": digest, "id": fid}
        STATE.parent.mkdir(parents=True, exist_ok=True)
        STATE.write_text(json.dumps(state, indent=1))  # save as we go; a crash resumes here

    STATE.parent.mkdir(parents=True, exist_ok=True)
    STATE.write_text(json.dumps(state, indent=1))
    print(f"[vault-kb] {len(files)} notes indexed: {added} added, {updated} updated, {removed} removed"
          + (f", {failed} failed" if failed else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
