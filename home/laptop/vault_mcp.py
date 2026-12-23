"""Vault tools for the rig's chat models (Open WebUI), served over MCP from the laptop.

The laptop holds the real vault (/home/ryan/obsidian/umich); the rig only has a copy that the
next sync overwrites, so edits have to land here. Open WebUI on the rig calls this over
Tailscale; only the rig's address (and this machine) may connect.

Every change to an existing note is backed up first (~/.local/state/vault-mcp/backups/<stamp>/)
and logged (~/.local/state/vault-mcp/edits.log). The vault is also git-synced, so history exists
twice. Deletes move notes to the vault's .trash/ like Obsidian does.
"""

from __future__ import annotations

import datetime
import os
import re
import shutil
import sys
from pathlib import Path

import uvicorn
from mcp.server.mcpserver import MCPServer
from mcp.server.mcpserver.exceptions import ToolError
from mcp.server.transport_security import TransportSecuritySettings

VAULT = Path(os.environ.get("VAULT_ROOT", "/home/ryan/obsidian/umich")).resolve()
STATE = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "vault-mcp"
ALLOWED_CLIENTS = set(os.environ.get("VAULT_MCP_CLIENTS", "100.101.139.22,127.0.0.1,::1").split(","))
PORT = int(os.environ.get("VAULT_MCP_PORT", "8765"))

# Never written to; .trash is only reached through delete_note.
PROTECTED = {".obsidian", ".git", ".trash", ".backups"}
SKIP_LISTING = PROTECTED | {"archive"}  # archive is hidden unless asked for by path
MAX_READ_LINES = 600

# The vault has a strict no-emoji rule.
EMOJI = re.compile(
    "[\U0001f000-\U0001faff\U00002600-\U000027bf\U0001f1e6-\U0001f1ff\U00002b00-\U00002bff"
    "\U0000fe0f\U0000200d\U00002300-\U000023ff]"
)

INSTRUCTIONS = """Tools for the user's Obsidian vault (University of Michigan class notes, course
planning in backpack/, career documents in career/). Paths are relative to the vault root, e.g.
"classes/quantum/recordings/Lecture 18 - Squeezed Light.md".

Before editing: find the note (search_notes or list_notes), read it (read_note), then make the
smallest change that does the job with edit_note (exact text replacement). Use write_note only
for new notes or when the user asks for a full rewrite. Keep the vault's conventions: Obsidian
Markdown, YAML frontmatter, [[wikilinks]], $...$ / $$...$$ math, callouts, and no emoji.
Ignore "Full Lecture Transcript" callouts unless asked about them. Tell the user which notes
you changed."""

mcp = MCPServer("vault", instructions=INSTRUCTIONS)


def _resolve(path: str, *, write: bool = False) -> Path:
    rel = path.strip().lstrip("/")
    if rel.startswith(str(VAULT).lstrip("/")):
        rel = rel[len(str(VAULT).lstrip("/")) :].lstrip("/")
    p = (VAULT / rel).resolve()
    if p != VAULT and VAULT not in p.parents:
        raise ToolError(f"{path!r} is outside the vault")
    parts = p.relative_to(VAULT).parts
    if write:
        if parts and parts[0] in PROTECTED:
            raise ToolError(f"{path!r} is in a protected folder ({parts[0]})")
        if p.suffix.lower() not in (".md", ".canvas", ".base"):
            raise ToolError("only Markdown (.md), .canvas and .base files can be written")
    return p


def _rel(p: Path) -> str:
    return str(p.relative_to(VAULT))


def _check_text(text: str) -> None:
    m = EMOJI.search(text)
    if m:
        raise ToolError(f"the vault has a no-emoji rule; remove {m.group()!r} and try again")


def _backup(p: Path) -> None:
    if not p.exists():
        return
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    dst = STATE / "backups" / stamp / _rel(p)
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(p, dst)


def _log(action: str, p: Path, detail: str = "") -> None:
    STATE.mkdir(parents=True, exist_ok=True)
    with open(STATE / "edits.log", "a", encoding="utf-8") as f:
        f.write(f"{datetime.datetime.now().isoformat(timespec='seconds')} {action} {_rel(p)} {detail}\n")


def _notes(folder: str = "", include_archive: bool = False):
    base = _resolve(folder) if folder else VAULT
    if not base.is_dir():
        raise ToolError(f"no folder {folder!r}")
    for p in sorted(base.rglob("*.md")):
        parts = p.relative_to(VAULT).parts
        if any(x.startswith(".") for x in parts) or parts[0] in PROTECTED:
            continue
        if parts[0] == "archive" and not include_archive and not folder.startswith("archive"):
            continue
        yield p


@mcp.tool()
def list_notes(folder: str = "", contains: str = "", include_archive: bool = False, limit: int = 200) -> str:
    """List note paths in the vault, optionally under a folder (e.g. "classes/stats") and/or
    with `contains` in the path. The archive is skipped unless include_archive is true."""
    out = [
        _rel(p)
        for p in _notes(folder, include_archive)
        if contains.lower() in _rel(p).lower()
    ]
    more = f"\n... and {len(out) - limit} more" if len(out) > limit else ""
    return "\n".join(out[:limit]) + more if out else "no notes found"


@mcp.tool()
def search_notes(query: str, folder: str = "", include_archive: bool = False, max_results: int = 30) -> str:
    """Case-insensitive text search across note contents (each word must appear on the line,
    or use the exact phrase in quotes). Returns `path:line: text` matches, transcripts skipped."""
    q = query.strip()
    if q.startswith('"') and q.endswith('"') and len(q) > 1:
        terms = [q[1:-1].lower()]
    else:
        terms = q.lower().split()
    if not terms:
        raise ToolError("empty query")
    hits: list[str] = []
    for p in _notes(folder, include_archive):
        in_transcript = False
        for i, line in enumerate(p.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
            if re.match(r"> \[!\w+\][-+]? .*Transcript", line):
                in_transcript = True
                continue
            if in_transcript:
                if line.startswith(">"):
                    continue
                in_transcript = False
            low = line.lower()
            if all(t in low for t in terms):
                hits.append(f"{_rel(p)}:{i}: {line.strip()[:240]}")
                if len(hits) >= max_results:
                    return "\n".join(hits) + "\n(more matches not shown)"
    if hits:
        return "\n".join(hits)
    return "no matches (try fewer or different words; Open WebUI's #vault search also finds related notes)"


@mcp.tool()
def read_note(path: str, start_line: int = 1, max_lines: int = MAX_READ_LINES) -> str:
    """Read a note. Lines are numbered; long notes come in pages (use start_line to continue)."""
    p = _resolve(path)
    if not p.is_file():
        raise ToolError(f"no note at {path!r}; use list_notes or search_notes to find it")
    lines = p.read_text(encoding="utf-8", errors="replace").splitlines()
    start = max(1, start_line)
    end = min(len(lines), start - 1 + min(max_lines, MAX_READ_LINES))
    body = "\n".join(f"{n}\t{lines[n - 1]}" for n in range(start, end + 1))
    tail = f"\n[lines {start}-{end} of {len(lines)}; continue with start_line={end + 1}]" if end < len(lines) else ""
    return f"{_rel(p)} ({len(lines)} lines)\n{body}{tail}"


@mcp.tool()
def edit_note(path: str, old_text: str, new_text: str, replace_all: bool = False) -> str:
    """Replace exact text in a note (copy old_text from read_note without the line numbers).
    old_text must appear exactly once unless replace_all is true. Empty new_text deletes it."""
    p = _resolve(path, write=True)
    if not p.is_file():
        raise ToolError(f"no note at {path!r}")
    if not old_text:
        raise ToolError("old_text is empty; use append_to_note or write_note to add text")
    _check_text(new_text)
    text = p.read_text(encoding="utf-8")
    n = text.count(old_text)
    if n == 0:
        raise ToolError("old_text not found; read the note again and copy the text exactly")
    if n > 1 and not replace_all:
        raise ToolError(f"old_text appears {n} times; include more surrounding text or set replace_all")
    _backup(p)
    p.write_text(text.replace(old_text, new_text) if replace_all else text.replace(old_text, new_text, 1), encoding="utf-8")
    _log("edit", p, f"{n if replace_all else 1} replacement(s)")
    return f"edited {_rel(p)} ({n if replace_all else 1} replacement(s))"


@mcp.tool()
def append_to_note(path: str, text: str) -> str:
    """Add text to the end of an existing note."""
    p = _resolve(path, write=True)
    if not p.is_file():
        raise ToolError(f"no note at {path!r}; use write_note to create it")
    _check_text(text)
    _backup(p)
    old = p.read_text(encoding="utf-8")
    sep = "" if old.endswith("\n") else "\n"
    p.write_text(old + sep + text.rstrip("\n") + "\n", encoding="utf-8")
    _log("append", p, f"{len(text)} chars")
    return f"appended to {_rel(p)}"


@mcp.tool()
def write_note(path: str, content: str, overwrite: bool = False) -> str:
    """Create a note (folders are created as needed). Replacing an existing note needs
    overwrite=true; prefer edit_note for changes to existing notes."""
    p = _resolve(path, write=True)
    _check_text(content)
    if p.exists() and not overwrite:
        raise ToolError(f"{path!r} already exists; use edit_note, or overwrite=true to replace it")
    existed = p.exists()
    _backup(p)
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(content if content.endswith("\n") else content + "\n", encoding="utf-8")
    _log("overwrite" if existed else "create", p, f"{len(content)} chars")
    return f"{'replaced' if existed else 'created'} {_rel(p)}"


@mcp.tool()
def move_note(path: str, new_path: str) -> str:
    """Move or rename a note. Wikilinks pointing at it are not updated."""
    src = _resolve(path, write=True)
    dst = _resolve(new_path, write=True)
    if not src.is_file():
        raise ToolError(f"no note at {path!r}")
    if dst.exists():
        raise ToolError(f"{new_path!r} already exists")
    dst.parent.mkdir(parents=True, exist_ok=True)
    src.rename(dst)
    _log("move", dst, f"from {path}")
    return f"moved {path} -> {_rel(dst)}"


@mcp.tool()
def delete_note(path: str) -> str:
    """Delete a note by moving it to the vault's .trash folder (recoverable in Obsidian)."""
    p = _resolve(path, write=True)
    if not p.is_file():
        raise ToolError(f"no note at {path!r}")
    dst = VAULT / ".trash" / p.name
    if dst.exists():
        dst = dst.with_stem(f"{dst.stem} {datetime.datetime.now():%Y%m%d-%H%M%S}")
    dst.parent.mkdir(parents=True, exist_ok=True)
    _backup(p)
    shutil.move(p, dst)
    _log("delete", dst, f"from {path}")
    return f"moved {path} to .trash/{dst.name}"


class OnlyFrom:
    """Refuse connections from anywhere but the rig and this machine."""

    def __init__(self, app, allowed: set[str]) -> None:
        self.app, self.allowed = app, allowed

    async def __call__(self, scope, receive, send):
        if scope["type"] in ("http", "websocket"):
            client = (scope.get("client") or ("", 0))[0]
            if client not in self.allowed:
                await send({"type": "http.response.start", "status": 403, "headers": [(b"content-type", b"text/plain")]})
                await send({"type": "http.response.body", "body": b"forbidden\n"})
                return
        await self.app(scope, receive, send)


def main() -> int:
    if not VAULT.is_dir():
        print(f"vault not found at {VAULT}", file=sys.stderr)
        return 1
    app = mcp.streamable_http_app(
        stateless_http=True,
        json_response=True,
        # Reached by IP over Tailscale; OnlyFrom does the access control.
        transport_security=TransportSecuritySettings(enable_dns_rebinding_protection=False),
        host="0.0.0.0",
    )
    uvicorn.run(OnlyFrom(app, ALLOWED_CLIENTS), host="0.0.0.0", port=PORT, log_level="warning")
    return 0


if __name__ == "__main__":
    sys.exit(main())
