"""Valise de voyage : durée couverte, place respectée, rien lancé sans accord."""
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402,F401
from faxel.core import suitcase  # noqa: E402

GO = 1024 ** 3


def video(name, minutes, position=0, watched=False):
    return {"path": name, "duration": minutes * 60, "position": position * 60, "watched": watched}


class Suitcase(unittest.TestCase):
    def test_started_first_then_new_then_seen(self):
        list_ = [video("vu", 60, watched=True), video("neuf", 60), video("commencé", 90, 60)]
        self.assertEqual(suitcase.choose(list_, 80 * 60), (["commencé", "neuf"], 90 * 60))
        self.assertEqual(suitcase.choose(list_, 140 * 60)[0], ["commencé", "neuf", "vu"])

    def test_not_much_too_long(self):
        list_ = [video("film", 150), video("a", 25), video("b", 30)]
        self.assertEqual(suitcase.choose(list_, 55 * 60)[0], ["a", "b"])
        self.assertEqual(suitcase.choose([video("film", 150)], 60 * 60)[0], ["film"], "mieux que rien")
        self.assertEqual(suitcase.choose([], 3600), ([], 0.0))
        self.assertEqual(suitcase.choose([{"path": "x"}, {"path": "y", "duration": "abc"}], 3600), ([], 0.0), "durée inconnue : pas proposée")

    def test_downloads_fit_the_free_space(self):
        waiting = [{"id": "gros", "size": 9 * GO, "duration": 7200}, {"id": "a", "size": GO, "duration": 3000},
                   {"id": "inconnu", "size": 0, "duration": 3000}, {"id": "b", "size": GO, "duration": 3000}, {"id": "c", "size": GO, "duration": 3000}]
        self.assertEqual(suitcase.fit(waiting, 6000, 3 * GO), (["a", "b"], 6000.0))
        self.assertEqual(suitcase.fit(waiting, 99999, 1.2 * GO)[0], [], "la réserve est respectée")
        self.assertEqual(suitcase.fit(waiting, 0, 99 * GO)[0], [])


class Bridge(unittest.TestCase):
    def setUp(self):
        from faxel import bridge
        self.bridge = bridge
        self.root = tempfile.mkdtemp()
        if bridge.S.manager is None:
            bridge.op_init({"documents": os.path.join(self.root, "d"), "data": os.path.join(self.root, "s"), "cache": os.path.join(self.root, "c")})
        self.path = os.path.join(self.root, "film.mp4")
        Path(self.path).write_bytes(b"x")

    def test_plan_then_pack_only_what_was_agreed(self):
        manager = self.bridge.S.manager
        before = manager._start
        manager._start = lambda job: None
        try:
            ids = manager.add_many([{"url": f"https://example.com/valise{i}", "paused": True, "title": f"Film {i}"} for i in range(2)])
            plan = self.bridge.op_suitcase({"do": "plan", "minutes": 60, "videos": [video(self.path, 30), video("/x/.coffre/prive.mp4", 30)]})
            self.assertEqual((plan["chosen"], plan["total"]), ([self.path], 1800.0))
            self.assertGreater(plan["free"], 0)
            self.assertTrue({"Film 0", "Film 1"} <= {item["title"] for item in plan["waiting"]})
            self.assertEqual([manager.job(i)["status"] for i in ids], ["paused", "paused"], "rien n'est lancé par la proposition")
            result = self.bridge.op_suitcase({"do": "pack", "name": "Voyage", "videos": [video(self.path, 30)], "jobs": [ids[0]]})
            self.assertEqual((result["added"], result["started"]), (1, 1))
            self.assertNotEqual(manager.job(ids[0])["status"], "paused")
            self.assertEqual(manager.job(ids[1])["status"], "paused")
            self.assertEqual(len(self.bridge.S.playlists.get(result["uid"])["items"]), 1)
            for ident in ids:
                manager.cancel(ident)
        finally:
            manager._start = before


if __name__ == "__main__":
    unittest.main()
