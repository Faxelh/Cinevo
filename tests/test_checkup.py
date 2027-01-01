"""Bilan de santé, double de la bibliothèque, pause demandée par YouTube."""
import datetime
import json
import os
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402
from faxel.core import checkup, config, errors, storage  # noqa: E402
from faxel.engine import manager as engine  # noqa: E402

ROBOT = "ERROR: [youtube] abc: Sign in to confirm you’re not a bot."


class Base(unittest.TestCase):
    def setUp(self):
        self.cfg = support.TempConfig().__enter__()

    def tearDown(self):
        self.cfg.__exit__(None, None, None)


class Copies(Base):
    def test_damaged_library_comes_back(self):
        history, playlists = storage.get_history(), storage.get_playlists()
        history.add({"title": "Film", "filepath": "/x/film.mp4", "media_type": "video"})
        vault = playlists.ensure_vault()["uid"]
        playlists.add_item(vault, "/x/secret.mp4", title="Secret")
        for path in (config.HISTORY_FILE, config.PLAYLISTS_FILE):
            Path(path).write_text('[{"title": "Fi', encoding="utf-8")
        storage._history = storage._playlists = None
        self.assertEqual([e["title"] for e in storage.get_history().entries()], ["Film"])
        self.assertEqual(storage.get_playlists().vault_paths(), {"/x/secret.mp4"} if isinstance(storage.get_playlists().vault_paths(), set) else ["/x/secret.mp4"])
        # Un fichier disparu aussi.
        Path(config.HISTORY_FILE).unlink(missing_ok=True)
        storage._history = None
        self.assertEqual(len(storage.get_history().entries()), 1)

    def test_cleared_history_leaves_nothing(self):
        history = storage.get_history()
        history.add({"title": "Film", "filepath": "/x/film.mp4", "media_type": "video"})
        self.assertTrue(os.path.exists(config.HISTORY_FILE + config.COPY))
        history.clear()
        self.assertFalse(os.path.exists(config.HISTORY_FILE + config.COPY))


class Checkup(Base):
    def test_points_and_cleaning(self):
        for name, size in (("vieux", 3_000_000), ("encours", 3_000_000)):
            os.makedirs(os.path.join(config.WORK_DIR, name))
            Path(config.WORK_DIR, name, "a.part").write_bytes(b"x" * size)
        good, empty = Path(config.DOCUMENTS_DIR, "a.mp4"), Path(config.DOCUMENTS_DIR, "b.mp4")
        good.write_bytes(b"x")
        empty.write_bytes(b"")
        entries = [{"filepath": str(good)}, {"filepath": str(empty)}, {"filepath": "/absent/c.mp4"}]
        points = {p["key"]: p for p in checkup.look(entries, {"encours"}, 2, "2020.01.01")}
        self.assertEqual((points["library"]["level"], points["library"]["count"]), ("warn", 1))
        self.assertEqual((points["empty"]["count"], points["queue"]["count"]), (1, 2))
        self.assertEqual((points["leftovers"]["level"], points["leftovers"]["size"]), ("warn", 3_000_000))
        self.assertEqual(points["engine"]["level"], "warn")
        self.assertEqual(checkup.clean({"encours"}), 3_000_000)
        self.assertEqual(os.listdir(config.WORK_DIR), ["encours"], "un téléchargement en cours n'est pas touché")
        self.assertTrue(good.exists() and empty.exists(), "la bibliothèque n'est jamais touchée")
        points = {p["key"]: p["level"] for p in checkup.look([{"filepath": str(good)}], {"encours"}, 0, "x")}
        self.assertEqual((points["library"], points["leftovers"], points["queue"]), ("ok", "ok", "ok"))
        self.assertNotIn("engine", points)

    def test_engine_age(self):
        self.assertEqual(checkup.engine_age("2026.12.12", datetime.date(2027, 1, 1)), 20)
        self.assertEqual(checkup.engine_age("2026.12.12.232900.dev0", datetime.date(2027, 1, 1)), 20)
        self.assertIsNone(checkup.engine_age(None))


class Rest(Base):
    def test_youtube_rests_and_others_go_on(self):
        self.assertEqual(errors.explain(ROBOT)[1], "robot")
        item = engine.DownloadManager({"max_parallel": 1, "auto_retry": True})
        item._closing = True
        try:
            ids = item.add_many([{"url": "https://www.youtube.com/watch?v=aaaaaaaaaaa"}, {"url": "https://www.youtube.com/watch?v=bbbbbbbbbbb"},
                                 {"url": "https://vimeo.com/123"}])
            first, second, other = (item._jobs[i] for i in ids)
            item._handle_failure(first, ROBOT)
            now = time.monotonic()
            self.assertEqual((first.status, second.status, other.status), ("retrying", "retrying", "queued"))
            self.assertTrue(first.not_before > now + 1000 and second.not_before > now + 1000 and other.not_before <= now)
            # Après la pause, un second refus s'arrête là : pas d'acharnement.
            item._handle_failure(first, ROBOT)
            self.assertEqual(first.status, "failed")
            self.assertTrue(item.retry(first.id))
            self.assertEqual((first.not_before, first.rested), (0.0, False))
        finally:
            item.shutdown()


if __name__ == "__main__":
    unittest.main()
