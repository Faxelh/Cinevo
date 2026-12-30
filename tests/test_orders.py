"""Mains libres : obéir au mot d'appel, jamais aux dialogues du film."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402
from faxel.core import orders  # noqa: E402


class Orders(unittest.TestCase):
    def test_shared_cases(self):
        rows = [r.split("|") for r in Path(support.fixture("orders.txt")).read_text(encoding="utf-8").splitlines() if not r.startswith("#")]
        self.assertEqual(len(rows), 26)
        for language, text, expected in rows:
            found = orders.parse(text, language)
            self.assertEqual(f"{found[0]} {found[1]}" if found else "", expected, text)

    def test_every_phrase_works_and_dialogue_does_not(self):
        for language, options in orders.WORDS.items():
            for order, phrases in options.items():
                for phrase in phrases:
                    self.assertIsNone(orders.parse(f"{phrase}, {phrase} !", language), phrase)
            for phrase in orders.phrases(language):
                self.assertIsNotNone(orders.parse(phrase, language), phrase)
            self.assertEqual(len({p for ps in options.values() for p in ps}), sum(map(len, options.values())))


if __name__ == "__main__":
    unittest.main()
