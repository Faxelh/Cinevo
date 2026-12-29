"""« Où en étais-je ? » : jamais rien après l'endroit de l'arrêt, et le même calcul sur les trois systèmes."""
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402
from faxel.core import recall  # noqa: E402


def cases():
    case = None
    for line in Path(support.fixture("recall.txt")).read_text(encoding="utf-8").splitlines():
        word, _, rest = line.partition(" ")
        values = rest.split()
        if word == "stop":
            case = {"stop": float(values[0]), "cues": [], "chapters": []}
        elif word == "cue":
            case["cues"].append((float(values[0]), float(values[1]), int(values[2])))
        elif word == "chapter":
            case["chapters"].append(float(values[0]))
        elif word == "expect":
            yield case, [int(v) for v in values]


class Recall(unittest.TestCase):
    def test_shared_cases(self):
        count = 0
        for case, expected in cases():
            clips = recall.plan(case["stop"], case["cues"], case["chapters"])
            self.assertEqual([round(start * 1000) for start, _end in clips], expected)
            self.assertTrue(all(end <= case["stop"] for _start, end in clips), "passage après l'arrêt")
            self.assertLessEqual(sum(end - start for start, end in clips), 30.001)
            count += 1
        self.assertEqual(count, 40)

    def test_nothing_to_show(self):
        self.assertEqual(recall.plan(3000, [], []), [])
        self.assertEqual(recall.plan(3000, [(10, 12, 0), (2000, 2002, 0)], []), [])
        self.assertEqual(recall.plan(60, [(10, 12, 30), (20, 22, 30)], [0, 30]), [])

    def test_due(self):
        day = 86_400
        self.assertFalse(recall.due(None, 10 * day))
        self.assertFalse(recall.due(0, 10 * day))
        self.assertFalse(recall.due(8 * day, 10 * day))
        self.assertTrue(recall.due(7 * day, 10 * day))

    def test_sounds_are_not_speech(self):
        self.assertEqual(recall.spoken("[Musique] (rires)"), 0)
        self.assertEqual(recall.spoken("♪ La vie en rose ♪"), 0)
        self.assertEqual(recall.spoken("[rires] Déjà là ?"), 6)

    def test_fast_on_a_long_film(self):
        cues = [(k * 3.0, k * 3.0 + 2, 25) for k in range(3600)]
        start = time.perf_counter()
        self.assertEqual(len(recall.plan(10_000, cues, [k * 60.0 for k in range(170)])), 5)
        self.assertLess(time.perf_counter() - start, 1)


if __name__ == "__main__":
    unittest.main()
