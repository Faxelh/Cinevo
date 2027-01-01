"""« Plus tard » : rien ne part tout seul, même après une fermeture ; « Tout démarrer » lance tout."""
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

from faxel.core import config  # noqa: E402
from faxel.engine.manager import DownloadManager  # noqa: E402


class Later(unittest.TestCase):
    def setUp(self):
        base = tempfile.mkdtemp()
        config.init(os.path.join(base, "d"), os.path.join(base, "s"), os.path.join(base, "c"))
        self.managers = []

    def tearDown(self):
        for manager in self.managers:
            manager.shutdown(save=False)

    def manager(self, keep=False):
        manager = DownloadManager({"max_parallel": 1})
        manager._start = lambda *_a, **_k: None
        manager.keep_paused = keep
        self.managers.append(manager)
        return manager

    def status(self, manager):
        return [job["status"] for job in manager.snapshot()]

    def test_later_survives_restart_then_starts(self):
        first = self.manager()
        first.add_many([{"url": f"https://example.com/{i}", "paused": True} for i in range(5)])
        self.assertEqual(self.status(first), ["paused"] * 5)
        first.shutdown()
        second = self.manager()
        self.assertEqual(second.resume_saved_queue(), 5)
        self.assertEqual(self.status(second), ["paused"] * 5)
        second._closing = True              # on regarde la file, sans rien télécharger
        second.resume_all()
        self.assertNotIn("paused", self.status(second))
        with open(config.QUEUE_FILE, encoding="utf-8") as file:
            self.assertFalse(any(item["paused"] for item in json.load(file)))

    def test_resume_starts_afresh(self):
        manager = self.manager()
        manager._closing = True
        job = manager._jobs[manager.add_many([{"url": "https://example.com/neuf"}])[0]]
        job.attempts, job.message = 3, "ancienne erreur"
        manager.pause(job.id)
        self.assertTrue(manager.resume(job.id))
        self.assertEqual((job.status, job.attempts, job.message), ("queued", 0, ""))

    def test_plain_pause_kept_only_on_computer(self):
        for keep in (True, False):
            manager = self.manager(keep)
            manager._closing = True
            ids = manager.add_many([{"url": f"https://example.com/p{keep}"}])
            manager.pause(ids[0])
            with open(config.QUEUE_FILE, encoding="utf-8") as file:
                self.assertEqual(json.load(file)[-1]["paused"], keep)


if __name__ == "__main__":
    unittest.main()
