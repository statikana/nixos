import unittest

import cosmo


class Replacements(unittest.TestCase):
    def test_applies_in_order(self):
        self.assertEqual(cosmo.apply_replacements("a b c", [{"old": "b", "new": "B"}, {"old": "B c", "new": "x"}]), "a x")

    def test_refuses_missing_or_repeated_text(self):
        with self.assertRaisesRegex(cosmo.CosmoError, "0 times"):
            cosmo.apply_replacements("a b", [{"old": "z", "new": "y"}])
        with self.assertRaisesRegex(cosmo.CosmoError, "2 times"):
            cosmo.apply_replacements("a a", [{"old": "a", "new": "y"}])
        with self.assertRaisesRegex(cosmo.CosmoError, "non-empty"):
            cosmo.apply_replacements("a", [{"old": "", "new": "y"}])


class Secrets(unittest.TestCase):
    def test_hidden_at_any_depth(self):
        out = cosmo.hide_secrets({"apiTokens": [{"name": "runner", "token": "pk_x"}], "keys": [{"label": "TeX", "token": "abc"}], "ok": True})
        self.assertEqual(out, {"apiTokens": [{"name": "runner", "token": "(hidden)"}], "keys": [{"label": "TeX", "token": "(hidden)"}], "ok": True})


if __name__ == "__main__":
    unittest.main()
