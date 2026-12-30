"""Séance à deux : deux lecteurs simulés restent ensemble, quoi que fasse chacun."""
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402,F401
from faxel.core import link, party  # noqa: E402
from test_link import free_ports  # noqa: E402


class Player:
    """Un lecteur vidéo : avance avec l'horloge, met un peu de temps à obéir."""

    def __init__(self, name="Film.mp4", position=0.0):
        self.name, self.base, self.playing, self.at = name, position, False, time.monotonic()
        self.orders = 0

    @property
    def position(self):
        return self.base + (time.monotonic() - self.at if self.playing else 0)

    def set(self, playing=None, position=None):
        self.base = self.position if position is None else position
        self.at = time.monotonic()
        if playing is not None:
            self.playing = playing


class Together(unittest.TestCase):
    def setUp(self):
        self.address, link.local_address = link.local_address, lambda: "127.0.0.1"
        ports = free_ports(2)
        self.links = [link.Link(tempfile.mkdtemp(), name, ports) for name in ("A", "B")]
        self.a, self.b = (party.Party(item) for item in self.links)

    def tearDown(self):
        link.local_address = self.address
        self.a.leave()
        self.b.leave()
        for item in self.links:
            item.stop()

    def meet(self):
        self.assertTrue(self.a.open())
        self.assertTrue(self.b.join(self.a.status()["code"]))
        end = time.time() + 2
        while not self.a.status()["together"] and time.time() < end:
            time.sleep(0.01)

    def play(self, one, two, seconds):
        """Au moins `seconds`, et assez de tours pour une machine lente."""
        end, turns = time.time() + seconds, 0
        while time.time() < end or turns < 8:
            turns += 1
            for side, player in ((self.a, one), (self.b, two)):
                order = side.tick(player.name, 5400, player.playing, player.position)
                if order:
                    player.set(order["playing"], order["position"])
                    player.orders += 1
            time.sleep(0.03)

    def test_play_pause_seek_from_both_sides(self):
        self.meet()
        one, two = Player(position=600), Player("film (1080p).mkv", 30)
        self.play(one, two, 0.4)
        self.assertTrue(self.a.status()["same"])
        self.assertAlmostEqual(two.position, 600, delta=0.5, msg="l'invité rejoint celui qui ouvre")
        time.sleep(party.SETTLE)
        one.set(playing=True)
        self.play(one, two, 0.4)
        self.assertTrue(two.playing)
        self.assertAlmostEqual(one.position, two.position, delta=0.5)
        time.sleep(party.SETTLE)
        self.play(one, two, 0.1)
        two.set(position=two.position + 300)            # l'invité avance de 5 minutes
        self.play(one, two, 0.4)
        self.assertAlmostEqual(one.position, two.position, delta=0.5)
        self.assertGreater(one.position, 890)
        time.sleep(party.SETTLE)
        two.set(playing=False)
        self.play(one, two, 0.4)
        self.assertFalse(one.playing)
        self.assertAlmostEqual(one.position, two.position, delta=0.5)

    def test_drift_is_corrected(self):
        self.meet()
        one, two = Player(position=600), Player(position=600)
        one.set(playing=True)
        self.play(one, two, party.SETTLE + 0.3)
        two.set(position=two.position - 2)              # l'invité a pris du retard (image figée)
        self.play(one, two, 0.4)
        self.assertAlmostEqual(one.position, two.position, delta=0.4)
        self.assertEqual(one.orders, 0, "celui qui est à l'heure n'est pas dérangé")

    def test_different_videos_do_not_mix(self):
        self.meet()
        one, two = Player("Film.mp4", 600), Player("Autre.mp4", 30)
        self.play(one, two, 0.4)
        self.assertEqual((one.orders, two.orders, self.b.status()["same"]), (0, 0, False))

    def test_leaving_and_one_use_code(self):
        self.a.open()
        code = self.a.status()["code"]
        with self.assertRaises(link.LinkError):
            self.b.join("AAAABBBBCCCCDDDD")
        self.b.join(code)
        third = party.Party(link.Link(tempfile.mkdtemp(), "C", self.links[0].ports))
        with self.assertRaises(link.LinkError):
            third.join(code)
        self.b.leave()
        end = time.time() + 3
        while self.a.status()["together"] and time.time() < end:
            time.sleep(0.02)
        self.assertTrue(self.a.status()["ended"])
        self.assertIsNone(self.a.tick("Film.mp4", 5400, True, 10))
        self.assertEqual([item.peers for item in self.links], [{}, {}], "personne n'est associé pour autant")


if __name__ == "__main__":
    unittest.main()
