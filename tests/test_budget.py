"""Budget Internet : ce qui est compté, l'arrêt au plafond, et la reprise toute seule."""
import os
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402,F401
from faxel.core import budget, config  # noqa: E402
from faxel.engine import downloader  # noqa: E402
from faxel.engine.manager import DownloadManager  # noqa: E402

GO = 1024 ** 3


class Base(unittest.TestCase):
    def setUp(self):
        base = tempfile.mkdtemp()
        config.init(os.path.join(base, "d"), os.path.join(base, "s"), os.path.join(base, "c"))
        budget._state, budget.metered = None, False
        self.month = budget._month

    def tearDown(self):
        budget._month, budget._state, budget.metered = self.month, None, False


class Budget(Base):
    def test_only_metered_connections_count(self):
        budget.count(500)
        self.assertEqual(budget.status()["used"], 0)
        budget.update(is_metered=True)
        budget.count(500)
        budget.count(-3)
        self.assertEqual(budget.status()["used"], 500)

    def test_cap_and_permission(self):
        budget.update(on=True, limit=1000, is_metered=True)
        budget.count(999)
        self.assertEqual(budget.reason(), "")
        budget.count(1)
        self.assertEqual(budget.reason(), budget.REACHED)
        budget.update(is_metered=False)
        self.assertEqual(budget.reason(), "", "en Wi-Fi, rien ne s'arrête")
        budget.update(is_metered=True, allow=True)
        self.assertEqual(budget.reason(), "")
        budget.update(limit=900)
        self.assertEqual(budget.reason(), budget.REACHED, "un nouveau plafond s'applique")
        budget.update(on=False)
        self.assertEqual(budget.reason(), "")

    def test_new_month_starts_at_zero_and_survives_restart(self):
        budget.update(on=True, limit=1000, is_metered=True)
        budget.count(1500)
        budget.flush()
        budget._state = None                    # l'app est rouverte
        self.assertEqual(budget.status()["used"], 1500)
        budget._month = lambda now=None: "2099-01"
        self.assertEqual((budget.status()["used"], budget.reason()), (0, ""))
        self.assertTrue(budget.status()["on"])

    def test_damaged_file(self):
        os.makedirs(config.DATA_DIR, exist_ok=True)
        for text in ("[]", "{", '{"used": "beaucoup", "limit": null, "on": "oui"}'):
            Path(config.DATA_DIR, "budget.json").write_text(text, encoding="utf-8")
            budget._state = None
            self.assertEqual((budget.status()["used"], budget.status()["on"]), (0, False))

    def test_advice(self):
        sizes = [("Meilleure", 4 * GO), ("1080p", 4 * GO), ("720p", 2 * GO), ("480p", GO), ("360p", GO // 2)]
        self.assertEqual(budget.advise(sizes, 20 * GO), "Meilleure")
        self.assertEqual(budget.advise(sizes, 9 * GO), "720p")
        self.assertEqual(budget.advise(sizes, GO), "360p")
        self.assertIsNone(budget.advise(sizes, GO // 4))
        self.assertIsNone(budget.advise([("720p", 0)], GO))
        self.assertIsNone(budget.advise(sizes, None))


class Queue(Base):
    def setUp(self):
        super().setUp()
        self.original, self.received = downloader.download, 0

        def fake(task, emit, stop, history):
            emit("phase", {"phase": "downloading"})
            for _ in range(60):
                if stop():
                    raise downloader.Stop()
                budget.count(100)
                self.received += 100
                time.sleep(0.005)
            return {"items": []}
        downloader.download = fake
        self.manager = DownloadManager({"max_parallel": 1})

    def tearDown(self):
        self.manager.shutdown(save=False)
        downloader.download = self.original
        super().tearDown()

    def wait(self, condition, seconds=40):
        end = time.time() + seconds
        while time.time() < end:
            if condition(self.manager.snapshot()):
                return True
            time.sleep(0.02)
        return False

    def test_stops_at_the_cap_then_resumes_alone(self):
        budget.update(on=True, limit=3000, is_metered=True)
        user = self.manager.add_many([{"url": "https://example.com/later", "paused": True}])[0]
        self.manager.add("https://example.com/a")
        self.manager.add("https://example.com/b")
        self.assertTrue(self.wait(lambda jobs: all(j["status"] == "paused" for j in jobs)))
        self.assertFalse(self.manager.has_active(), "rien ne tourne pendant l'attente")
        self.assertEqual([j["message"] for j in self.manager.snapshot()[1:]], [budget.REACHED] * 2)
        stopped = self.received
        time.sleep(1.3)
        self.assertEqual(self.received, stopped, "plus aucun octet après le plafond")
        budget.update(is_metered=False)         # retour du Wi-Fi
        self.manager.set_hold("")
        self.assertTrue(self.wait(lambda jobs: [j["status"] for j in jobs[1:]] == ["done", "done"]))
        self.assertEqual(self.manager.job(user)["status"], "paused", "« plus tard » attend toujours l'utilisateur")

    def test_hold_keeps_new_downloads_waiting(self):
        self.manager.set_hold("Données mobiles")
        self.manager.add("https://example.com/c")
        self.assertTrue(self.wait(lambda jobs: jobs[0]["status"] == "paused"))
        self.assertEqual(self.received, 0)
        self.manager.set_hold("")
        self.assertTrue(self.wait(lambda jobs: jobs[0]["status"] == "done"))

    def test_held_jobs_come_back_after_restart(self):
        self.manager.keep_paused = True
        self.manager.set_hold("Données mobiles")
        self.manager.add("https://example.com/d")
        self.wait(lambda jobs: jobs[0]["status"] == "paused")
        self.assertFalse(config.read_json(config.QUEUE_FILE, [])[0]["paused"])


class Sizes(unittest.TestCase):
    def test_estimates(self):
        formats = [{"format_id": "v7", "vcodec": "avc1.64001f", "acodec": "none", "height": 720, "ext": "mp4", "protocol": "https", "url": "x", "filesize": 700},
                   {"format_id": "v3", "vcodec": "avc1.42001e", "acodec": "none", "height": 360, "ext": "mp4", "protocol": "https", "url": "x", "tbr": 8},
                   {"format_id": "a", "vcodec": "none", "acodec": "mp4a.40.2", "ext": "m4a", "protocol": "https", "url": "x", "filesize": 50}]
        self.assertEqual(downloader.estimated_sizes(formats, 1), {"Meilleure": 750, "720p": 750, "360p": 1050, "audio": 50})
        formats[2].pop("filesize")
        self.assertEqual(downloader.estimated_sizes(formats, None), {}, "taille inconnue : rien n'est inventé")


if __name__ == "__main__":
    unittest.main()
