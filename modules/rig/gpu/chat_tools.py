"""What the rig's chat models (Open WebUI) can look up on peckhamr.com, served over MCP on localhost.
Read-only.

  - The user's notes and files: the same search as Ask in Cosmo (src/lib/server/search in the site's
    repo), with a token that may do that and nothing else (SEARCH_TOKEN_FILE).
  - The University of Michigan course planner at peckhamr.com/courses, through its public API
    (src/routes/courses/api): catalog search, course details with prerequisites and enrollment,
    program requirements, roadmap checks and auto-built plans, what-if majors and double majors.
"""

from __future__ import annotations

import functools
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

import uvicorn
from mcp.server.mcpserver import MCPServer
from mcp.server.mcpserver.exceptions import ToolError
from mcp.server.transport_security import TransportSecuritySettings

SITE = os.environ.get("SITE_URL", "https://peckhamr.com").rstrip("/")
API = f"{SITE}/courses/api"
PORT = int(os.environ.get("CHAT_TOOLS_PORT", "8766"))

INSTRUCTIONS = """search_notes_and_files looks through everything the user has for their classes: their
notes, and the slides, lecture recordings, homework, exams, syllabi and papers in their Cosmo
drive. Use it before answering anything about their courses, and cite what you used as
[title, place](link). If it finds nothing, say so.

The other tools are the University of Michigan course planner (peckhamr.com/courses).
Course codes look like "EECS 280" (subject, space, number). Terms look like "FA26" (Fall 2026)
or "WN27" (Winter 2027). Programs are keys such as "ce" (Computer Engineering, the default),
"cs_eng", "ee", "math"; list_programs shows them all.

The user is a Computer Engineering student. Their completed and planned courses are in their
vault under backpack/ (use the vault tools to read them) when a question depends on what they
have already taken. Say which data came from the planner."""

mcp = MCPServer("site", instructions=INSTRUCTIONS)


def _call(path: str, params: dict[str, Any] | None = None, body: dict[str, Any] | None = None, key: str = "") -> Any:
    url = path if path.startswith("http") else f"{API}{path}"
    if params:
        q = {k: v for k, v in params.items() if v not in (None, "", [])}
        if q:
            url += "?" + urllib.parse.urlencode(q)
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method="POST" if body is not None else "GET",
        headers={"Content-Type": "application/json", "User-Agent": "rig-chat-tools/1", **({"X-Auth-Key": key} if key else {})},
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        try:
            said = json.loads(e.read().decode())
            detail = said.get("detail") or said.get("error")
        except Exception:
            detail = None
        raise ToolError(f"the site said {e.code}: {detail or e.reason}") from e
    except urllib.error.URLError as e:
        raise ToolError(f"the site is unreachable: {e.reason}") from e


def compact(fn):
    """Tool results as compact JSON text: pretty-printed JSON wastes the model's context."""

    @functools.wraps(fn)
    def wrapper(*args, **kwargs) -> str:
        return json.dumps(fn(*args, **kwargs), separators=(",", ":"), ensure_ascii=False)

    wrapper.__annotations__ = {**fn.__annotations__, "return": str}
    return wrapper


def _codes(xs: list[str] | None) -> list[str]:
    return [" ".join(x.upper().split()) for x in (xs or []) if x.strip()]


@mcp.tool()
@compact
def search_notes_and_files(question: str, course: str = "", notes_only: bool = False, limit: int = 8) -> Any:
    """Passages from the user's class notes and files (slides, recordings by the minute, homework,
    solutions, exams, syllabi, papers, scans) that answer a question. It goes by meaning as well as
    by words, so ask it the whole question, with the terms a textbook would use. `course` narrows it
    to one course folder of the vault, e.g. "quantum" or "eecs280". Each passage has the link that
    opens it at its page, slide or minute. Search again with other words if the first try misses."""
    with open(os.environ["SEARCH_TOKEN_FILE"]) as f:
        key = f.read().strip()
    found = _call(f"{SITE}/notes/api", body={"action": "passages", "question": question, "course": course,
                                             "notes_only": notes_only, "limit": max(1, min(limit, 15))}, key=key)
    return found["passages"] or "Nothing in their notes or files matched."


@mcp.tool()
@compact
def search_courses(
    query: str = "",
    subject: str = "",
    offered: str = "",
    program: str = "",
    limit: int = 25,
) -> Any:
    """Search the catalog by words in the code or title. Filters: subject ("EECS"), offered
    (a term like "WN27") and program (category labels are relative to it)."""
    return _call(
        "/courses",
        {"q": query, "subject": subject.upper(), "offered": offered.upper(), "program": program,
         "limit": max(1, min(limit, 100))},
    )


@mcp.tool()
@compact
def course_details(code: str, program: str = "") -> Any:
    """Everything about one course: description, credits, terms offered, enrollment and
    sections, enforced and advisory prerequisites, and which courses it unlocks."""
    detail = _call(f"/courses/{urllib.parse.quote(' '.join(code.upper().split()))}", {"program": program})
    # Long unlock breakdowns crowd the context; the flat list is enough.
    if isinstance(detail, dict):
        detail.pop("unlocks_breakdown", None)
    return detail


@mcp.tool()
@compact
def list_programs() -> Any:
    """The majors and programs the planner knows (key and name) and the terms it has data for."""
    d = _call("/bootstrap")
    return {
        "programs": [{"key": p.get("key"), "name": p.get("label") or p.get("name")} for p in d.get("programs", [])],
        "terms": d.get("terms"),
        "default_program": d.get("default_program"),
    }


@mcp.tool()
@compact
def program_requirements(program: str = "ce") -> Any:
    """A program's requirement categories (core, electives, ...) with the courses that count
    toward each, plus its tracks."""
    d = _call("/bootstrap", {"program": program})
    return {
        "program": d.get("program"),
        "categories": d.get("categories"),
        "tracks": d.get("tracks"),
        "mde_courses": d.get("mde_courses"),
    }


@mcp.tool()
@compact
def check_plan(
    semesters: dict[str, list[str]],
    completed: list[str] | None = None,
    in_progress: list[str] | None = None,
    program: str = "ce",
) -> Any:
    """Check a multi-term plan for prerequisite order, term availability, credit load and
    workload. `semesters` maps a term to its courses, e.g. {"WN27": ["EECS 370", "EECS 215"],
    "FA27": ["EECS 373"]}. `completed` and `in_progress` are courses already taken."""
    terms = []
    for tid, courses in semesters.items():
        t = tid.strip().upper().replace(" ", "")
        season, yy = t[:2], t[2:]
        if season not in ("FA", "WN", "SP", "SU") or not yy.isdigit():
            raise ToolError(f"term {tid!r} should look like FA26 or WN27")
        year = 2000 + int(yy[-2:])
        names = {"FA": "Fall", "WN": "Winter", "SP": "Spring", "SU": "Summer"}
        terms.append({"id": t, "label": f"{names[season]} {year}", "season": season, "year": year,
                      "courses": _codes(courses)})
    res = _call("/roadmap", body={
        "action": "validate", "program": program, "semesters": terms,
        "completed": _codes(completed), "in_progress": _codes(in_progress),
    })
    return res.get("report", res)


@mcp.tool()
@compact
def build_plan(
    target_courses: list[str],
    completed: list[str] | None = None,
    in_progress: list[str] | None = None,
    start_term: str = "WN27",
    max_credits_per_term: int = 16,
    program: str = "ce",
) -> Any:
    """Build a term-by-term plan that reaches the target courses, pulling in missing
    prerequisites in a valid order."""
    t = start_term.strip().upper().replace(" ", "")
    if t[:2] not in ("FA", "WN", "SP", "SU") or not t[2:].isdigit():
        raise ToolError("start_term should look like WN27")
    return _call("/roadmap", body={
        "action": "autobuild", "program": program, "target_courses": _codes(target_courses),
        "completed": _codes(completed), "in_progress": _codes(in_progress),
        "start_season": t[:2], "start_year": 2000 + int(t[2:][-2:]),
        "max_credits_per_term": max_credits_per_term,
    })


@mcp.tool()
@compact
def what_if_majors(completed: list[str], in_progress: list[str] | None = None) -> Any:
    """How far the given courses get toward every major the planner knows (progress per program)."""
    return _call("/whatif", body={"action": "majors", "completed": _codes(completed),
                                  "in_progress": _codes(in_progress)})


@mcp.tool()
@compact
def prerequisite_path(
    target_courses: list[str],
    completed: list[str] | None = None,
    in_progress: list[str] | None = None,
    program: str = "ce",
) -> Any:
    """The critical path of prerequisites to the target courses: what to take first and the
    fewest terms needed."""
    return _call("/whatif", body={"action": "critical_path", "program": program,
                                  "target_courses": _codes(target_courses),
                                  "completed": _codes(completed), "in_progress": _codes(in_progress)})


@mcp.tool()
@compact
def second_programs() -> Any:
    """Minors, second majors and supplemental studies available for double-counting checks."""
    return _call("/dual")


@mcp.tool()
@compact
def check_second_program(
    secondary_key: str,
    secondary_type: str = "minor",
    completed: list[str] | None = None,
    in_progress: list[str] | None = None,
    planned: list[str] | None = None,
    primary_key: str = "ce",
) -> Any:
    """Progress toward a minor or second major (secondary_type: minor, major or
    supplemental_studies) alongside the primary program, including courses that double-count."""
    return _call("/dual", body={
        "primary_key": primary_key, "secondary_type": secondary_type, "secondary_key": secondary_key,
        "completed": _codes(completed), "in_progress": _codes(in_progress), "planned": _codes(planned),
    })


def main() -> int:
    app = mcp.streamable_http_app(
        stateless_http=True,
        json_response=True,
        transport_security=TransportSecuritySettings(enable_dns_rebinding_protection=False),
    )
    uvicorn.run(app, host="127.0.0.1", port=PORT, log_level="warning")
    return 0


if __name__ == "__main__":
    sys.exit(main())
