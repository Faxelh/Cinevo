import os
import tempfile
import unittest
from unittest import mock

import support  # noqa: F401
from faxel.core import config, follow, formats
from faxel.engine import downloader


def fmt(ident, height, vcodec, tbr, ext="mp4", acodec="none", **more):
    return dict(format_id=ident, height=height, vcodec=vcodec, acodec=acodec, tbr=tbr, ext=ext, protocol="https", url="u", **more)


FORMATS = [fmt("137", 1080, "avc1.64", 4400), fmt("136", 720, "avc1.4d", 2200), fmt("399", 1080, "av01.0", 2100), fmt("401", 2160, "av01.0", 9000),
           fmt("248", 1080, "vp9", 2600, "webm"), fmt("hv", 1080, "hvc1.1", 3000), fmt("drm", 1080, "avc1", 9999, has_drm=True),
           dict(format_id="140", vcodec="none", acodec="mp4a.40.2", ext="m4a", abr=128, protocol="https", url="u", language="fr"),
           dict(format_id="140-en", vcodec="none", acodec="mp4a.40.2", ext="m4a", abr=128, protocol="https", url="u", language="en")]


class Choices(unittest.TestCase):
    def test_streams(self):
        found = formats.streams(FORMATS, 600)
        self.assertEqual({(s["codec"], s["height"]) for s in found}, {("h264", 1080), ("h264", 720), ("h265", 1080), ("av1", 1080), ("av1", 2160)})
        self.assertTrue(all(s["size"] > 0 for s in found))
        self.assertNotIn("drm", [s["id"] for s in found])

    def test_choose(self):
        pick = lambda **k: formats.choose(FORMATS, "video", **k)          # noqa: E731
        self.assertEqual(pick()["video"]["format_id"], "137")              # sans choix : rien ne change
        self.assertEqual(pick(codec="av1", quality="1080p")["video"]["format_id"], "399")
        self.assertEqual(pick(codec="h265")["video"]["format_id"], "hv")
        self.assertEqual(pick(stream="136", codec="h264")["video"]["format_id"], "136")
        self.assertEqual(pick(stream="parti", codec="h264", quality="720p")["video"]["format_id"], "136")
        self.assertEqual(pick(audio_lang="en")["audio"]["format_id"], "140-en")
        self.assertEqual(formats.choose([FORMATS[1], FORMATS[7]], "video", codec="av1")["video"]["format_id"], "136")

    def test_separate_only(self):
        self.assertEqual(formats.choose([FORMATS[0], FORMATS[7]], "video", quality="720p")["video"]["format_id"], "137")

    def test_subtitles(self):
        info = {"subtitles": {"fr": [{"ext": "vtt", "data": "WEBVTT"}], "xx": [{"ext": "json3", "url": "u"}]}, "automatic_captions": {"en-orig": [{"ext": "srt", "data": "1"}], "de": [{"ext": "srt"}]}}
        self.assertEqual([(s["code"], s["auto"]) for s in downloader._subtitle_languages(info)], [("fr", False), ("en-orig", True)])
        with tempfile.TemporaryDirectory() as folder:
            saved = downloader._save_subtitles(info, ["fr", "xx", "en-orig", "absent"], os.path.join(folder, "Film"), None, lambda: False)
            self.assertEqual(sorted(os.listdir(folder)), ["Film.en-orig.srt", "Film.fr.vtt"])
            self.assertEqual(len(saved), 2)


class Follow(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        patch = mock.patch.object(config, "DATA_DIR", folder.name)
        patch.start()
        self.addCleanup(patch.stop)
        self.started = []

    def tick(self, urls, now, ident=None):
        return follow.tick(lambda _u: [{"url": u, "title": u[-2:]} for u in urls], lambda items, item: self.started.append([i["url"] for i in items]), ident, now)

    def test_new_episodes_once(self):
        base = "https://site.test/serie/"
        follow.follow(base, "Série", [base + "e1", base + "e2"], every=24, now=0)
        self.assertEqual(self.tick([base + "e1", base + "e2", base + "e3"], 3600), [])
        self.assertEqual(self.tick([base + "e4", base + "e3", base + "e2"], 90000), [("Série", 2)])
        self.assertEqual(self.started, [[base + "e3", base + "e4"]])
        self.assertEqual(self.tick([base + "e4", base + "e3"], 200000), [])
        self.assertEqual(follow.listing()[0]["added"], 2)
        follow.follow(base, "Série", [], every=6, now=0)            # le même suivi, pas un deuxième
        self.assertEqual(len(follow.listing()), 1)

    def test_failure_pause_later(self):
        follow.follow("https://site.test/a", "A", [], now=0)

        def broken(_url):
            raise RuntimeError("panne")
        self.assertEqual(follow.tick(broken, None, now=90000), [])
        self.assertEqual(follow.listing()[0]["error"], "panne")
        follow.pause(follow.listing()[0]["id"], True)
        follow.later([{"url": "https://site.test/v", "title": "V"}], None, 1000)
        self.assertEqual(self.tick(["https://site.test/n"], 10 ** 7), [("V", 1)])
        self.assertEqual([i["title"] for i in follow.listing()], ["A"])
        follow.remove(follow.listing()[0]["id"])
        self.assertEqual(follow.listing(), [])


if __name__ == "__main__":
    unittest.main()
