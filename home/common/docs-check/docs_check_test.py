"""python3 home/common/docs-check/docs_check_test.py"""

import subprocess
import tempfile
import unittest
from pathlib import Path

import docs_check as d


class Docs(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        home = Path(self.tmp.name)
        self.write(home / "nixos/modules/rig/gpu/ml.nix", "systemd.services.ollama = { };")
        self.write(home / "site/package.json", '{"scripts": {"verify": "x"}}')
        self.write(home / "site/docs/ops.md", "# When it's down\n")
        self.write(home / "site/src/a.ts", "// see src/b.ts and ~/other/x.ts\nconst x = 'src/none.ts';\n")
        for repo in ("nixos", "site"):
            subprocess.run(["git", "init", "-q", str(home / repo)], check=True)
        self.home = home

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, path: Path, text: str):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def found(self, text: str, repo: str = "site") -> list[str]:
        self.write(self.home / repo / "README.md", text)
        known = {n: d.Tree(self.home / n) for n in ("nixos", "site")}
        check = d.Check(known, [])
        check.markdown(self.home / repo / "README.md", known[repo])
        return [what for _, _, what in check.found]

    def test_what_is_there_passes(self):
        self.assertEqual(self.found("`gpu/ml.nix`, `ml.nix`, `src/a.ts`, `docs/`, `nixos/modules/rig/`, `npm run verify`, [x](docs/ops.md#when-its-down), `journalctl -u ollama -e`"), [])
        self.assertEqual(self.found("`/srv/cosmo`, `src/<app>/x.ts`, `*.ts`, `https://a.b/c.md`, `0.5/s`, `say hello`"), [])

    def test_what_is_gone_is_found(self):
        self.assertEqual(len(self.found("`src/b.ts`, `gone.nix`, `npm run walk`, [x](docs/ops.md#nope), [y](no.md), `systemctl status nginx`")), 6)
        self.assertEqual(self.found("[x](https://github.com/statikana/nixos/blob/main/modules/x.nix)"), ["https://github.com/statikana/nixos/blob/main/modules/x.nix isn't there"])
        self.assertEqual(self.found("```bash\nnpm run nope\n```"), ["npm run nope: no such script"])

    def test_comments_count_and_strings_do_not(self):
        tree = d.Tree(self.home / "site")
        check = d.Check({"site": tree, "nixos": d.Tree(self.home / "nixos")}, [])
        check.comments(self.home / "site/src/a.ts", tree)
        self.assertEqual([w for _, _, w in check.found], ["src/b.ts isn't there"])

    def test_a_repo_that_is_not_here_is_left_alone(self):
        tree = d.Tree(self.home / "site")
        check = d.Check({"site": tree}, [])
        self.write(self.home / "site/README.md", "`modules/rig/x.nix`, `src/b.ts`")
        check.markdown(self.home / "site/README.md", tree)
        self.assertEqual([w for _, _, w in check.found], ["src/b.ts isn't there"])


if __name__ == "__main__":
    unittest.main()
