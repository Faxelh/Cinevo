import datetime
import json
import random
import unittest

from faxel.core import insights

NOW = datetime.datetime(2026, 12, 27, 21, 10)


def ago(days, hour=21, minute=0):
    return (NOW - datetime.timedelta(days=days)).replace(hour=hour, minute=minute).timestamp()


def journal():
    events, days = [], {}
    for d in range(40):
        for k in range(3):
            title = f"Titre {(d * 3 + k) % 7}"
            events.append({"path": title, "title": title, "video": k == 2, "start": ago(d, 20, 50 - k * 6), "seconds": 200})
        days[(NOW - datetime.timedelta(days=d)).strftime("%Y-%m-%d")] = {"video": 200, "audio": 400}
    return events, days


class Insights(unittest.TestCase):
    def blocks(self, **args):
        result = insights.build(args, NOW)
        json.dumps(result)
        return result, {b["id"]: b for b in result["blocks"]}

    def test_texts(self):
        for texts in list(insights.TEXTS.values()) + [t for b in insights.BADGES for t in b[3:]]:
            self.assertEqual(len(texts), 5)
            self.assertTrue(all(texts))

    def test_empty(self):
        result, b = self.blocks(lang="fr")
        self.assertEqual([x["id"] for x in result["blocks"]], ["level", "goal", "year", "challenge", "badges"])
        self.assertEqual(result["level"]["level"], 1)
        self.assertFalse(any(i["done"] for i in b["badges"]["items"]))

    def test_full(self):
        events, days = journal()
        for lang in insights.LANGS:
            result, b = self.blocks(events=events, days=days, lang=lang, goal=30, reviews=[{"stars": 5, "date": NOW.timestamp()}])
            self.assertFalse([x for x in json.dumps(result, ensure_ascii=False).split('"') if "{" in x and "}" in x and len(x) < 40 and x.strip("{}[], :0123456789.") != "" and "{" + "n}" in x])
        self.assertEqual(result["streak"], 40)
        self.assertEqual(len(b["clock"]["values"]), 24)
        self.assertEqual(b["clock"]["peak"], 20)
        self.assertEqual(len(b["calendar"]["cells"]), 84)
        self.assertTrue({i["id"] for i in b["badges"]["items"] if i["done"]} >= {"first", "hour", "streak30", "repeat"})
        self.assertGreaterEqual(len(b["now"]["items"]), 3)
        self.assertGreaterEqual(len(b["story"]["pages"]), 5)
        self.assertAlmostEqual(b["goal"]["value"], 600 / 1800, 2)

    def test_forgotten_and_memories(self):
        events = [{"path": "a", "title": "A", "video": False, "start": ago(30), "seconds": 900}]
        _, b = self.blocks(events=events, days={})
        self.assertEqual(b["forgotten"]["items"][0]["path"], "a")
        self.assertEqual(b["memories"]["items"][0]["detail"], insights.TEXTS["ago30"][0])

    def test_levels_grow(self):
        last = 0
        for hours in range(0, 3000, 7):
            head = insights.build({"total": hours * 3600}, NOW)["level"]
            self.assertGreaterEqual(head["level"], last)
            self.assertTrue(0 <= head["value"] < 1, head)
            last = head["level"]

    def test_year_story_goes_beyond_the_last_plays(self):
        """L'historique ne sait plus rien de mars, le relevé si."""
        now = datetime.datetime(2027, 1, 1, 10)
        months = {"2026-03": {"m": {"title": "Mars", "video": False, "seconds": 90000, "plays": 400}},
                  "2026-12": {"d": {"title": "Décembre", "video": False, "seconds": 900, "plays": 3}, "v": {"title": "Film", "video": True, "seconds": 5000, "plays": 1}}}
        days = {"2026-03-10": {"audio": 90000}, "2026-12-20": {"audio": 900, "video": 5000}}
        events = [{"path": "d", "title": "Décembre", "video": False, "start": datetime.datetime(2026, 12, 20, 9).timestamp(), "seconds": 300}]
        b = {x["id"]: x for x in insights.build({"events": events, "days": days, "months": months, "lang": "fr"}, now)["blocks"]}
        self.assertEqual(b["story"]["title"], "Votre année 2026")
        self.assertIn("Mars", [p["big"] for p in b["story"]["pages"]])
        self.assertEqual(b["month"]["title"], "Bilan : décembre 2026")
        self.assertIn("Décembre", [p["big"] for p in b["month"]["pages"]])
        self.assertNotIn("Mars", [p["big"] for p in b["month"]["pages"]])
        self.assertEqual((b["year"]["title"], b["year"]["value"]), ("Votre objectif 2027", 0))
        self.assertEqual((len(b["months"]["values"]), b["months"]["peak"], b["months"]["labels"]), (12, 1, ["fév", "mai", "aoû", "nov"]))
        later = {x["id"] for x in insights.build({"events": events, "days": days, "months": months}, now.replace(day=9))["blocks"]}
        self.assertNotIn("month", later)

    def test_year_goal(self):
        now = datetime.datetime(2027, 4, 10, 12)
        days = {(now.date() - datetime.timedelta(days=d)).isoformat(): {"audio": 3600} for d in range(100)}
        block = lambda goal: next(x for x in insights.build({"days": days, "yearGoal": goal, "lang": "fr"}, now)["blocks"] if x["id"] == "year")     # noqa: E731
        self.assertEqual((block(200)["value"], block(200)["text"]), (0.5, "À ce rythme, environ 365 h à la fin de l'année."))
        self.assertEqual(block(100)["text"], "Objectif de l'année atteint !")

    def test_bad_data(self):
        rng = random.Random(3)
        junk = [None, "x", -1, 1e30, float("nan"), {}, [], True, "2026-13-40"]
        for _ in range(400):
            pick = lambda: rng.choice(junk)          # noqa: E731
            insights.build({"events": [{"path": pick(), "title": pick(), "video": pick(), "start": pick(), "seconds": pick()}, pick()],
                            "days": {str(pick()): pick(), "2026-12-01": {"video": pick()}}, "reviews": [{"stars": pick(), "date": pick()}, pick()],
                            "goal": pick(), "yearGoal": pick(), "months": pick() if rng.random() < .3 else {str(pick()): pick(), "2026-11": {"a": pick(), "b": {"title": pick(), "seconds": pick(), "plays": pick()}}}, "total": pick(), "lang": pick()}, NOW)


if __name__ == "__main__":
    unittest.main()
