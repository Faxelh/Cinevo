"""Voix claire (Windows) : dialogues montés, sons forts adoucis, jamais de saturation."""
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "windows" / "cinevo_win"))

import pytest  # noqa: E402

numpy = pytest.importorskip("numpy")
import voiceclear  # noqa: E402

RATE = 48000


def tone(frequency, level, seconds=1.0):
    t = numpy.arange(int(RATE * seconds)) / RATE
    wave = (numpy.sin(2 * numpy.pi * frequency * t) * level).astype(numpy.float32)
    return numpy.stack((wave, wave), axis=1)


def run(sound, size=1024):
    work = voiceclear.Filter(RATE, 2)
    out = numpy.concatenate([work.process(sound[i:i + size]) for i in range(0, len(sound), size)])
    half = len(sound) // 2
    ratio = (numpy.square(out[half:]).mean() + 1e-12) / (numpy.square(sound[half:]).mean() + 1e-12)
    return 10 * numpy.log10(ratio), numpy.abs(out).max(), out


class Voice(unittest.TestCase):
    def test_levels(self):
        quiet, loud, rumble = run(tone(1500, 0.02))[0], run(tone(1500, 0.9))[0], run(tone(50, 0.9))[0]
        self.assertTrue(7 < quiet < 14, quiet)
        self.assertLess(loud, -1)
        self.assertLess(rumble, loud - 2)
        self.assertLess(run(tone(1500, 0.0005))[0], 6, "le souffle n'est pas monté")

    def test_never_saturates_and_silence_stays_silent(self):
        for sound in (tone(1500, 0.9), tone(50, 1.0), tone(2500, 1.5)):
            self.assertLessEqual(run(sound)[1], 0.991)
        self.assertEqual(run(numpy.zeros((4800, 2), numpy.float32))[1], 0)

    def test_block_size_does_not_matter(self):
        """Des morceaux de son plus ou moins longs donnent le même résultat, sans clic entre eux."""
        sound = tone(700, 0.2)
        a, b = run(sound, 960)[2], run(sound, 4800)[2]
        self.assertEqual(a.shape, sound.shape)
        self.assertLess(numpy.abs(a[RATE // 2:] - b[RATE // 2:]).max(), 0.02)
        self.assertLess(numpy.abs(numpy.diff(a[RATE // 2:, 0])).max(), 0.06)

    def test_fast_enough(self):
        sound, start = tone(700, 0.2, 10), time.perf_counter()
        run(sound)
        self.assertLess(time.perf_counter() - start, 5, "au moins deux fois plus rapide que la lecture")


if __name__ == "__main__":
    unittest.main()
