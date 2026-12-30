"""Alerte flashs : le même calcul sur les trois systèmes, et ce qui doit (ou ne doit pas) être signalé."""
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402
from faxel.core.flashes import FlashFinder, merge  # noqa: E402


class Flashes(unittest.TestCase):
    def test_shared_cases(self):
        found, finder, name = {}, None, ""
        for line in Path(support.fixture("flashes.txt")).read_text(encoding="utf-8").splitlines():
            word, _, rest = line.partition(" ")
            if word == "case":
                name, finder = rest, FlashFinder(8)
            elif word == "expect":
                found[name] = " ".join(f"{round(a * 1000)}-{round(b * 1000)}" for a, b in finder.spans)
                self.assertEqual(found[name], rest, name)
            elif word.isdigit():
                finder.feed(int(word) / 1000, [int(v) for v in rest.split()])
        for name in ("stroboscope-10hz", "eclairs-3hz", "eclairs-5hz", "un-quart", "deux-passages"):
            self.assertTrue(found[name], name)
        for name in ("eclairs-2hz", "petite-zone", "faible-ecart", "tres-clair", "fondu", "film-ordinaire", "coupes-rapides"):
            self.assertFalse(found[name], name)

    def test_merge(self):
        self.assertEqual(merge([(9, 10), (1, 2), (2.5, 4), (3, 3.5)]), [(1, 4), (9, 10)])

    def test_speed(self):
        finder, start = FlashFinder(144), time.perf_counter()
        for k in range(1500):
            finder.feed(k / 25, [(k * 7 + i) % 256 for i in range(144)])
        self.assertLess(time.perf_counter() - start, 5, "une minute de film en moins de cinq secondes")


if __name__ == "__main__":
    unittest.main()
