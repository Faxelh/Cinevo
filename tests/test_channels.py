import datetime
import json
import time
import unittest

from faxel.core import channels

NOW = datetime.datetime(2026, 12, 30, 21, 10)


def media(name, minutes, **more):
    return {"path": name, "title": name, "duration": minutes * 60, "uploader": "", "date": "20/11/2026 10:00", **more}


class Channels(unittest.TestCase):
    def blocks(self, now=NOW, **args):
        result = channels.build(args, now)
        json.dumps(result)
        return {b["id"]: b for b in result["blocks"]}

    def test_texts(self):
        for key, texts in channels.TEXTS.items():
            self.assertEqual(len(texts), 5, key)
            self.assertEqual(len({text.count("{") for text in texts}), 1, key)

    def test_nothing_or_broken(self):
        self.assertEqual(list(self.blocks()), ["empty"])
        self.assertEqual(list(self.blocks(videos=[media("a", 0), {"path": "b", "title": "b", "duration": "?"}, {}], lang="xx")), ["empty"])

    def test_time_goes_on_without_anyone(self):
        videos = [media(f"v{k}", 5 + k) for k in range(6)]
        first = self.blocks(videos=videos)["clips"]["items"]
        self.assertEqual(first, self.blocks(videos=list(reversed(videos)))["clips"]["items"], "le même programme sur chaque appareil")
        later = self.blocks(NOW + datetime.timedelta(minutes=1), videos=videos)["clips"]["items"]
        if later[0]["path"] == first[0]["path"]:
            self.assertEqual(later[0]["at"], first[0]["at"] + 60)
        else:
            self.assertEqual(later[0]["path"], first[1]["path"])

    def test_the_grid_has_no_hole_all_day(self):
        items = [{"path": f"v{k}", "length": 60.0 * (3 + k)} for k in range(5)]
        now, stop, previous = NOW, NOW + datetime.timedelta(hours=30), None
        while now < stop:
            shown = channels.grid(items, "x", now, 3)
            for (item, start), (_next, following) in zip(shown, shown[1:]):
                self.assertEqual(start + datetime.timedelta(seconds=item["length"]), following)
            item, start = shown[0]
            self.assertTrue(start <= now < start + datetime.timedelta(seconds=item["length"]))
            self.assertNotEqual(shown[0][0]["path"], shown[1][0]["path"], "jamais deux fois de suite")
            if previous and start.hour != 5:
                self.assertEqual((item["path"], start), previous, "ce qui était annoncé passe bien ensuite")
            previous = (shown[1][0]["path"], shown[1][1])
            now = shown[1][1]

    def test_which_channels(self):
        videos = [media("film1", 90), media("film2", 100)] + [media(f"c{k}", 6, uploader="Zaz TV") for k in range(4)]
        videos += [media(f"n{k}", 7, date="28/12/2026 10:00") for k in range(3)] + [media(f"o{k}", 8, date="01/06/2026 10:00") for k in range(3)]
        found = self.blocks(videos=videos, songs=[media(f"s{k}", 3) for k in range(5)], lang="fr")
        self.assertEqual(list(found), ["cinema", "clips", "radio", "fresh", "author-Zaz TV", "past"])
        self.assertEqual(found["author-Zaz TV"]["title"], "Chaîne Zaz TV")
        self.assertRegex(found["cinema"]["items"][0]["detail"], r"^En ce moment, jusqu'à \d\d:\d\d$")
        self.assertRegex(found["cinema"]["items"][1]["detail"], r"^à \d\d:\d\d · 1 h \d+ min$")
        same = self.blocks(videos=[media(f"n{k}", 7, date="28/12/2026 10:00") for k in range(3)])
        self.assertEqual(list(same), ["clips"], "pas deux chaînes identiques")

    def test_big_library_is_quick(self):
        started = time.perf_counter()
        self.blocks(videos=[media(f"v{k}", 1 + k % 90) for k in range(5000)], songs=[media(f"s{k}", 3) for k in range(5000)])
        self.assertLess(time.perf_counter() - started, 2)


if __name__ == "__main__":
    unittest.main()
