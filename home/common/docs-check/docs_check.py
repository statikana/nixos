"""Finds what docs and comments name and isn't there any more: files, links, headings, npm scripts, services.

    docs-check             the repo you're in
    docs-check DIR...      these repos or folders with docs
    docs-check --all       every repo, Cosmo's Homelab folder, and what Claude Code keeps about them

It knows ~/nixos and every repo in ~/statikana, so a doc in one that names a file in another is
checked too, and `ml.nix` or `gpu/ml.nix` will do for modules/rig/gpu/ml.nix. In Markdown it looks at links and
at what's between backticks, in code only at full paths in comments. What has a placeholder in it
(<name>, *, $X) is left alone, and so is anything outside the repos, like /srv/cosmo.

It can't tell whether a sentence is true, only whether what it names exists.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from functools import cache
from pathlib import Path

HOME = Path.home()
CODE = "ts js mjs svelte nix py sh rs css sql toml yaml yml md html".split()
COMMENTED = {f".{e}" for e in "ts js mjs svelte nix py sh rs toml".split()}
ABSENT = "isn't there"


def git(repo: Path, *args: str) -> str:
    return subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True).stdout


class Tree:
    """The files of a repo, or of a folder that isn't one."""

    def __init__(self, root: Path):
        self.root = root
        self.repo = (root / ".git").exists()
        listed = git(root, "ls-files", "-co", "--exclude-standard").splitlines() if self.repo else [str(p.relative_to(root)) for p in root.rglob("*") if p.is_file()]
        self.files = {f for f in listed if (root / f).is_file()}
        self.dirs = {str(d) for f in self.files for d in Path(f).parents if str(d) != "."}
        self.names = {f.rpartition("/")[2] for f in self.files}
        self.tops = {f.split("/")[0] for f in self.files if "/" in f}

    def has(self, path: str) -> bool:
        path = path.rstrip("/")
        return path in ("", ".") or path in self.files or path in self.dirs

    def ends_with(self, path: str) -> bool:
        """`gpu/ml.nix` for modules/rig/gpu/ml.nix."""
        path = path.rstrip("/")
        return self.has(path) or ("/" not in path and path in self.names) or any(p.endswith("/" + path) for p in (*self.files, *self.dirs))

    def ignored(self, path: str) -> bool:
        return self.repo and subprocess.run(["git", "-C", str(self.root), "check-ignore", "-q", path]).returncode == 0

    @cache
    def npm(self) -> set[str]:
        try:
            return set(json.loads((self.root / "package.json").read_text()).get("scripts", {}))
        except (OSError, ValueError):
            return set()


@cache
def headings(path: Path) -> set[str]:
    """The anchors GitHub gives a page's headings."""
    text = re.sub(r"^```.*?^```", "", path.read_text(errors="replace"), flags=re.S | re.M)
    out = set()
    for h in re.findall(r"^#+ (.+)$", text, flags=re.M):
        h = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", h).strip().lower()
        out.add(re.sub(r"[^\w\- ]", "", h).replace(" ", "-"))
    return out


class Check:
    def __init__(self, known: dict[str, Tree], others: list[Tree]):
        self.known = known  # by the repo's name
        self.others = others  # Cosmo's Homelab, the vault
        nixos = known.get("nixos")
        self.services = " ".join((nixos.root / f).read_text(errors="replace") for f in sorted(nixos.files) if f.endswith(".nix")) if nixos else None
        self.found: list[tuple[str, int, str]] = []

    def path(self, token: str, tree: Tree, doc: Path, *, exact: bool = False) -> bool:
        """Is what this names there? True too when it can't be told from here."""
        token = token.split("#")[0].split(":")[0].removeprefix("./")
        for prefix, repos in (("~/nixos", None), ("~/statikana/", self.known)):
            if token == prefix or token.startswith(prefix.rstrip("/") + "/"):
                rest = token.removeprefix(prefix).lstrip("/")
                name = "nixos" if repos is None else rest.partition("/")[0]
                rest = rest if repos is None else rest.partition("/")[2]
                other = self.known.get(name)
                return other is None or other.has(rest) or (other.root / rest).exists()
        if token.startswith(("/", "~")):
            return True
        if (doc.parent / token).exists() or tree.has(token):
            return True
        # magic-engine/docs/design.md, Homelab/todo.md
        first, _, rest = token.partition("/")
        if any(t.root.name == first and (t.has(rest) or (t.root / rest).exists()) for t in (*self.known.values(), *self.others)):
            return True
        if exact:
            return False
        if any(t.ends_with(token) for t in (tree, *self.known.values(), *self.others)) or tree.ignored(token):
            return True
        # Claude's own notes also name files of work that isn't in any of these.
        if not tree.repo and tree not in self.others and "/" not in token:
            return True
        # It may be in a repo that this machine doesn't have.
        return "nixos" not in self.known and token.split("/")[0] not in tree.tops

    def link(self, target: str, tree: Tree, doc: Path) -> str | None:
        ours = re.match(r"https://github\.com/statikana/([\w.-]+)/(?:blob|tree)/[\w.-]+/([^#?]*)(?:#(.*))?$", target)
        if ours:
            other = self.known.get(ours[1])
            if other is None:
                return None
            file, anchor = other.root / ours[2], ours[3]
        elif re.match(r"[a-z]+:|/|<|#$", target):
            return None
        else:
            path, _, anchor = target.partition("#")
            file = doc.parent / path if path else doc
        if not file.exists():
            return ABSENT
        if anchor and file.suffix == ".md" and anchor not in headings(file.resolve()):
            return f"has no heading #{anchor}"
        return None

    def markdown(self, doc: Path, tree: Tree) -> None:
        text = doc.read_text(errors="replace")
        for n, line in enumerate(text.splitlines(), 1):
            for target in re.findall(r"\]\(([^)\s]+)\)", line):
                wrong = self.link(target, tree, doc)
                if wrong:
                    self.say(doc, n, f"{target} {wrong}")
            for code in re.findall(r"`([^`]+)`", line) or ([line] if line.startswith(("    ", "\t")) else []):
                self.code(code, doc, n, tree)
        for block in re.finditer(r"^```\w*\n(.*?)^```", text, flags=re.S | re.M):
            start = text[: block.start()].count("\n") + 2
            for i, line in enumerate(block[1].splitlines()):
                self.commands(line, doc, start + i, tree)

    def code(self, code: str, doc: Path, n: int, tree: Tree) -> None:
        self.commands(code, doc, n, tree)
        if not re.search(r"[\s<>*{}$|…]|\.\.\.|://", code) and re.fullmatch(rf"[\w@~.\-/\[\]+()]+(\.({'|'.join(CODE)})|/)(:\d+)?", code) and "/" in code.rstrip("/") + ("" if code.endswith("/") else "/"):
            if not self.path(code, tree, doc):
                self.say(doc, n, f"{code} {ABSENT}")

    def commands(self, code: str, doc: Path, n: int, tree: Tree) -> None:
        for script in re.findall(r"\bnpm run (?:--silent )?([\w:-]+)", code):
            if script not in (tree.npm() or {s for t in self.known.values() for s in t.npm()}):
                self.say(doc, n, f"npm run {script}: no such script")
        if self.services is None:
            return
        for unit in re.findall(r"\b(?:journalctl\b[^|;&]*? -u|systemctl (?:status|start|stop|restart)) ([a-z][\w@.-]*)", code):
            name = re.sub(r"\.(service|timer|mount|socket)$", "", unit)
            if unit.endswith(".mount") or re.search(rf"(?<![\w-]){re.escape(name)}(?![\w-])", self.services):
                continue
            self.say(doc, n, f"{unit}: no such service in nixos")

    def comments(self, file: Path, tree: Tree) -> None:
        for n, line in enumerate(file.read_text(errors="replace").splitlines(), 1):
            m = re.search(r"(?:^\s*(?:#|//|\*|/\*|<!--)|\s(?:#|//|/\*)\s)(.*)", line)
            if not m:
                continue
            for token in re.findall(rf"(?<![\w/.$}}~-])(~?[\w.\-]*(?:/[\w.\-\[\]]+)+\.(?:{'|'.join(CODE)}))(?![\w*<])", m[1]):
                first = token.split("/")[0]
                if token.startswith(("~/nixos/", "~/statikana/")) or first in tree.tops or first in {"src", "modules"}:
                    if not self.path(token, tree, file):
                        self.say(file, n, f"{token} {ABSENT}")

    def say(self, doc: Path, n: int, what: str) -> None:
        found = (str(doc), n, what)
        if found not in self.found:
            self.found.append(found)

    def all_of(self, tree: Tree) -> None:
        for f in sorted(tree.files):
            path = tree.root / f
            if path.is_symlink():
                continue
            if path.suffix == ".md":
                self.markdown(path, tree)
            elif tree.repo and path.suffix in COMMENTED and path.stat().st_size < 500_000:
                self.comments(path, tree)


def main(args: list[str]) -> int:
    if args and args[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0
    known = {p.name: Tree(p) for p in [HOME / "nixos", *sorted((HOME / "statikana").glob("*"))] if (p / ".git").exists()}
    homelab = next((Tree(p) for p in (HOME / "Cosmo/Homelab", HOME / "Homelab") if p.is_dir() and any(p.iterdir())), None)
    vault = HOME / "obsidian/umich"
    others = [t for t in (homelab, Tree(vault) if vault.is_dir() else None) if t]
    if args == ["--all"]:
        trees = [*known.values(), *([homelab] if homelab else [])]
        trees += [Tree(p) for p in sorted((HOME / ".claude/projects").glob("*/memory")) if re.search(r"-(nixos|statikana.*)$", p.parent.name)]
        trees += [Tree(p) for p in sorted((HOME / ".claude/skills").glob("*")) if p.name in ("cosmo", "site-shot")]
    else:
        roots = [Path(a).resolve() for a in args] or [Path(git(Path.cwd(), "rev-parse", "--show-toplevel").strip() or ".").resolve()]
        trees = [next((t for t in known.values() if t.root == r), None) or Tree(r) for r in roots]
    check = Check(known, others)
    for t in trees:
        check.all_of(t)
    for doc, n, what in check.found:
        print(f"{doc.replace(str(HOME), '~')}:{n}: {what}")
    if check.found:
        print(f"docs-check: {len(check.found)} to fix", file=sys.stderr)
    return 1 if check.found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
