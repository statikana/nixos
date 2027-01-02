"""python3 -m unittest test_order (in this folder)

The flyout's tabs are in the order of the icons that open them, in both layouts of the bar."""

import ast
import json
import re
import unittest
from pathlib import Path

HERE = Path(__file__).parent
BAR = HERE.parent.parent / "desktop/waybar"


def tabs():
    code = ast.parse((HERE / "waybar-flyout.py").read_text())
    named = (n for n in code.body if isinstance(n, ast.Assign) and ast.unparse(n.targets[0]) == "TABS")
    return [tab for tab, _icon, _label in ast.literal_eval(next(named).value)]


def opened_by(layout):
    """The tabs this layout's icons open, from left to right."""
    text = (BAR / layout / "config.jsonc").read_text()
    bar = json.loads(re.sub(r"^\s*//.*$", "", text, flags=re.M))

    def walk(modules):
        for name in modules:
            module = bar[name]
            yield from walk(module.get("modules", []))
            yield from re.findall(r"flyout-ctl\.sh toggle (\w+)", module.get("on-click", ""))

    return list(dict.fromkeys(walk(bar["modules-left"] + bar["modules-center"] + bar["modules-right"])))


class Order(unittest.TestCase):
    def test_minimal_opens_every_tab_in_order(self):
        self.assertEqual(opened_by("minimal"), tabs())

    def test_full(self):
        opened = opened_by("full")
        self.assertEqual(opened, [t for t in tabs() if t in opened])


if __name__ == "__main__":
    unittest.main()
