import datetime
import json
import time
import unittest

from faxel.core import ideas

NOW = datetime.datetime(2026, 12, 30, 21, 10)


def media(name, minutes, **more):
    return {"path": name, "title": name, "duration": minutes * 60, "position": 0, "watched": False, "uploader": "", "date": "30/12/2026 10:00", **more}


def play(name, days, seconds=600, video=False):
    return {"path": name, "title": name, "video": video, "start": (NOW - datetime.timedelta(days=days)).timestamp(), "seconds": seconds}


class Ideas(unittest.TestCase):
    def blocks(self, **args):
        result = ideas.build(args, NOW)
        json.dumps(result)
        return {b["id"]: b for b in result["blocks"]}

    def names(self, block):
        return [i["path"] for i in block["items"]]

    def test_texts(self):
        for key, texts in ideas.TEXTS.items():
            self.assertEqual(len(texts), 5, key)
            self.assertEqual(len({text.count("{") for text in texts}), 1, key)

    def test_whole_hours(self):
        labels = [t["label"] for t in ideas.build({"lang": "fr"}, NOW)["times"]]
        self.assertEqual(labels, ["10 min", "20 min", "30 min", "45 min", "1 h", "1 h 30 min", "2 h"])

    def test_empty_or_broken(self):
        self.assertEqual(list(self.blocks()), ["empty"])
        self.assertEqual(list(self.blocks(videos=[{"path": "x"}, {}], events=[None, {"start": "?"}], minutes="abc", seed=None, lang="xx")), ["empty"])
        self.assertIn("draw", self.blocks(videos=[{"path": "x", "title": "x", "duration": None}]), "durée inconnue : la pioche marche quand même")

    def test_time_never_exceeded(self):
        videos = [media(f"v{m}", m) for m in (7, 11, 13, 19, 50, 95)]
        for minutes in ideas.TIMES:
            for seed in range(5):
                found = self.blocks(videos=videos, minutes=minutes, seed=seed)
                total = sum(int(n[1:]) for n in self.names(found["time"]))
                self.assertLessEqual(total, minutes)
        self.assertEqual(sorted(self.names(self.blocks(videos=videos, minutes=30)["time"])), ["v11", "v19"], "le mieux rempli")
        self.assertNotIn("time", self.blocks(videos=[media("film", 120)], minutes=30))

    def test_only_the_rest_of_a_started_video_counts(self):
        found = self.blocks(videos=[media("film", 120, position=100 * 60)], minutes=30, lang="fr")
        self.assertEqual(self.names(found["time"]), ["film"])
        self.assertEqual(found["time"]["items"][0]["detail"], "encore 20 min")
        self.assertEqual(self.names(found["finish"]), ["film"])
        fresh = self.blocks(videos=[media("film", 120, position=100 * 60)], events=[play("film", 0, video=True)])
        self.assertNotIn("finish", fresh, "vue aujourd'hui : pas oubliée")

    def test_same_author_and_never_opened(self):
        songs = [media("a", 3, uploader="Zaz"), media("b", 3, uploader="Zaz"), media("c", 3, uploader="Inconnu", date="01/12/2026 09:00")]
        found = self.blocks(songs=songs, events=[play("a", 1), play("c", 1)], lang="fr")
        self.assertEqual((found["like"]["title"], self.names(found["like"])), ("Parce que vous aimez Zaz", ["b"]))
        self.assertNotIn("never", found, "ajouté aujourd'hui, ou déjà joué")
        found = self.blocks(songs=songs, lang="fr")
        self.assertEqual((self.names(found["never"]), found["never"]["items"][0]["detail"]), (["c"], "depuis 29 jours"))

    def test_radio_mixes_and_stays(self):
        songs = [media(f"s{k}", 3) for k in range(20)]
        events = [play(f"s{k}", 1) for k in range(10)]
        first = self.names(self.blocks(songs=songs, events=events, seed=3)["radio"])
        self.assertEqual(first, self.names(self.blocks(songs=songs, events=events, seed=3)["radio"]))
        self.assertNotEqual(first, self.names(self.blocks(songs=songs, events=events, seed=4)["radio"]))
        self.assertEqual((len(first), len(set(first)), sum(int(n[1:]) < 10 for n in first)), (12, 12, 6))

    def test_big_library_is_quick(self):
        videos = [media(f"v{k}", 1 + k % 90) for k in range(5000)]
        started = time.perf_counter()
        self.blocks(videos=videos, songs=[media(f"s{k}", 3) for k in range(5000)], events=[play(f"s{k}", k % 30) for k in range(400)], minutes=120)
        self.assertLess(time.perf_counter() - started, 2)


if __name__ == "__main__":
    unittest.main()
