"""Espace enfant : durée, code, essais."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

from faxel.core import kids  # noqa: E402


class Kids(unittest.TestCase):
    def test_rules(self):
        self.assertEqual([kids.valid_code(c) for c in ("123", "1234", "12345678", "123456789", "12a4", "", "١٢٣٤")],
                         [False, True, True, False, False, False, False])
        self.assertEqual((kids.remaining(30, 600), kids.remaining(30, 5000), kids.remaining(0, 9999)), (1200.0, 0.0, None))
        self.assertEqual([kids.counted(g) for g in (1.0, 5.0, 5.1, 0, -3, 90000)], [1.0, 5.0, 0.0, 0.0, 0.0, 0.0])
        self.assertEqual([kids.wait(n) for n in (0, 4, 5, 6, 9, 500)], [0.0, 0.0, 60.0, 120.0, 900.0, 900.0])

    def test_code_is_never_stored(self):
        salt, digest = kids.lock("4826")
        self.assertTrue(kids.opens("4826", salt, digest))
        for wrong in ("4827", "", None, "48260"):
            self.assertFalse(kids.opens(wrong, salt, digest))
        self.assertNotIn("4826", digest + salt)
        self.assertNotEqual(kids.lock("4826")[1], digest)
        self.assertFalse(kids.opens("4826", "abîmé", digest))


if __name__ == "__main__":
    unittest.main()
