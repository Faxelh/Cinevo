"""« Jeux et tops » : chaque carte dit vrai, et rien ne casse avec des données abîmées."""
import datetime
import json
import random
import unittest

import support  # noqa: F401
from faxel.core import club, insights

NOW = datetime.datetime(2027, 1, 20, 21, 10)


def media(name, minutes, author="", days=0):
    return {"path": name, "title": name, "duration": minutes * 60, "uploader": author, "date": (NOW - datetime.timedelta(days=days)).strftime("%d/%m/%Y 10:00")}


def play(name, days, seconds=600, video=False, hour=21):
    return {"path": name, "title": name, "video": video, "start": (NOW - datetime.timedelta(days=days)).replace(hour=hour, minute=0).timestamp(), "seconds": seconds}


SONGS = [media(f"{chr(65 + k)} chanson", 3 + k % 4, f"Auteur {k % 3}", k * 9) for k in range(24)]
VIDEOS = [media(f"{chr(90 - k)} vidéo", 10 * (k + 1), "Chaîne", k * 20) for k in range(6)]


class Club(unittest.TestCase):
    def blocks(self, now=NOW, **args):
        result = club.build({"songs": SONGS, "videos": VIDEOS, "lang": "fr", **args}, now)
        json.dumps(result)
        return {b["id"].split("-")[0]: b for b in result["blocks"]}

    def test_texts(self):
        rows = [*club.TEXTS.items(), *((b[0], t) for b in club.BINGO for t in b[3:])]
        for key, texts in rows:
            self.assertEqual(len(texts), 5, key)
            self.assertEqual(len({tuple(sorted(part.split("}")[0] for part in text.split("{")[1:])) for text in texts}), 1, key)
        for table in (club.DAYS, club.SHORT, insights.MONTHS):
            self.assertEqual({len(set(row)) for row in table}, {len(table[0])})

    def test_empty(self):
        self.assertEqual(list(self.blocks(songs=[], videos=[])), ["empty"])

    def test_everything_shows_up(self):
        events = [play(SONGS[k % 9]["path"], d, 200 + 90 * k) for d in range(0, 45) for k in range(3)]
        days = {(NOW - datetime.timedelta(days=d)).date().isoformat(): {"audio": 600 + d} for d in range(45)}
        shown = self.blocks(events=events, days=days)
        self.assertLessEqual({"quiz0", "quiz1", "quiz2", "bingo", "tapeA", "tapeB", "past", "special", "abc", "authors", "versus", "week", "numbers", "grow", "hits"}, set(shown))
        for lang in insights.LANGS:
            text = json.dumps(club.build({"songs": SONGS, "videos": VIDEOS, "events": events, "days": days, "lang": lang}, NOW), ensure_ascii=False)
            for name in "tnmyufkdh":
                self.assertNotIn("{" + name + "}", text)

    def test_chart_moves(self):
        events = [play("a", 1, 900), play("b", 2, 600), play("c", 3, 300), play("b", 9, 900), play("a", 10, 300), play("z", 10, 200)]
        items = self.blocks(events=events)["hits"]["items"]
        self.assertEqual([i["title"] for i in items], ["1. a", "2. b", "3. c"])
        self.assertEqual([i["detail"].split(" · ")[0] for i in items], ["▲ 1", "▼ 1", "Nouveau"])
        self.assertNotIn("hits", self.blocks(events=events[:2]))

    def test_quiz_has_one_right_answer(self):
        long = {m["title"]: m["duration"] for m in SONGS + VIDEOS}
        for seed in range(40):
            result = club.build({"songs": SONGS, "videos": VIDEOS, "events": [play(SONGS[k]["path"], 2, 60 * 2 ** k) for k in range(6)], "seed": seed, "lang": "fr"}, NOW)
            for quiz in [b for b in result["blocks"] if b["kind"] == "quiz"]:
                right = [i["title"] for i in quiz["items"] if i["done"]]
                self.assertEqual(len(right), 1)
                self.assertEqual(len({i["title"] for i in quiz["items"]}), len(quiz["items"]))
                self.assertIn(right[0], quiz["labels"][1])
                if quiz["big"] == club.TEXTS["q_long"][0]:
                    self.assertEqual(right[0], max((i["title"] for i in quiz["items"]), key=long.get))

    def test_tape_sides_fit_and_do_not_repeat(self):
        for seed in range(20):
            shown = self.blocks(seed=seed)
            sides = [[i["path"] for i in shown[f"tape{f}"]["items"]] for f in "AB"]
            length = {m["path"]: m["duration"] for m in SONGS}
            self.assertFalse(set(sides[0]) & set(sides[1]))
            self.assertTrue(all(sum(length[p] for p in side) <= 1800 for side in sides))

    def test_bingo_counts_this_month_only(self):
        last_month = [play("x", 25, 4000, hour=h) for h in (5, 12, 23)]
        before = self.blocks(events=last_month)["bingo"]
        self.assertFalse(any(i["done"] for i in before["items"]))
        self.assertEqual(len(before["items"]), 16)
        names = {"night", "repeat", "hour"}
        found = {i["id"]: i["done"] for i in self.blocks(events=[play("x", 2, 1500, hour=22)] * 3)["bingo"]["items"]}
        self.assertTrue(all(found[name] for name in names & set(found)))
        grids = {tuple(i["id"] for i in self.blocks(now=NOW.replace(month=m))["bingo"]["items"]) for m in range(1, 13)}
        self.assertGreater(len(grids), 10, "une grille par mois")

    def test_alphabet(self):
        shown = self.blocks(songs=[media(t, 3) for t in ("Été", "école", "99 ballons", "« Zoo »", "Bleu", "Arc", "Île", "Œuvre", "Ñandú")], videos=[], events=[play("Été", 1)])["abc"]
        self.assertEqual("".join(i["id"] for i in shown["items"]), "ABEINZ")
        self.assertEqual([i["id"] for i in shown["items"] if i["done"]], ["E"])
        russian = self.blocks(songs=[media(t, 3) for t in ("Арбуз", "Весна", "Ёлка", "Дом", "Жизнь", "Йога", "Мир")], videos=[])["abc"]
        self.assertEqual("".join(i["id"] for i in russian["items"]), "АВДЕЖЙМ")

    def test_bad_data(self):
        rng, junk = random.Random(5), [None, "x", -1, 1e30, float("nan"), {}, [], True, "2026-13-40", "31/12/1999"]
        for _ in range(300):
            pick = lambda: rng.choice(junk)          # noqa: E731
            item = lambda: {"path": pick(), "title": pick(), "duration": pick(), "uploader": pick(), "date": pick(), "position": pick(), "watched": pick()}     # noqa: E731
            club.build({"songs": [item() for _ in range(8)], "videos": [item() for _ in range(8)], "lang": pick(), "seed": pick(), "rated": [pick(), pick()], "days": pick(),
                        "events": [{"path": pick(), "title": pick(), "video": pick(), "start": pick(), "seconds": pick()} for _ in range(6)]}, NOW)


if __name__ == "__main__":
    unittest.main()
