"""La voix d'origine est gardée ; une autre voix n'arrive que si on la demande."""
import sys
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402
from faxel.core import formats, voices  # noqa: E402
from faxel.engine import downloader  # noqa: E402

MPD = """<MPD xmlns="urn:mpeg:dash:schema:mpd:2011"><Period>
<AdaptationSet contentType="audio"><Role value="{r1}"/><Representation id="1" mimeType="audio/mp4"/></AdaptationSet>
<AdaptationSet contentType="audio"><Role value="{r2}"/><Representation id="2" mimeType="audio/mp4"/></AdaptationSet>
</Period></MPD>"""


def tracks():
    return [{"format_id": "v", "vcodec": "avc1.64001f", "acodec": "none", "height": 720, "ext": "mp4", "protocol": "https", "url": "https://x/v"},
            {"format_id": "1", "vcodec": "none", "acodec": "mp4a.40.2", "ext": "m4a", "protocol": "https", "url": "https://x/1", "abr": 64},
            {"format_id": "2", "vcodec": "none", "acodec": "mp4a.40.2", "ext": "m4a", "protocol": "https", "url": "https://x/2", "abr": 128}]


class Guess(unittest.TestCase):
    def test_languages(self):
        self.assertEqual(voices.guess("Au Suivant… Votre Première Dame, c'est pour vous"), "fr")
        self.assertEqual(voices.guess("How to cook this with your friends and family"), "en")
        self.assertEqual(voices.guess("Cómo hacer esto para que no se rompa"), "es")
        self.assertEqual(voices.guess("مرحبا بكم في القناة"), "ar")
        self.assertEqual(voices.guess("Josee 123 #fyp https://x.y"), "")

    def test_captions_tell_the_language(self):
        self.assertEqual(voices.spoken({"title": "x", "automatic_captions": {"fr_FR": []}}), "fr")


class Reading(unittest.TestCase):
    def read(self, spoken, choice="", platform="facebook", app="en"):
        asked, before = [], voices.app_language
        voices.app_language = lambda: app
        try:
            info = downloader._in_right_voice(platform, choice, lambda code: asked.append(code) or {"language": spoken, "n": len(asked)})
        finally:
            voices.app_language = before
        return asked, info

    def test_page_read_again_in_the_language_of_the_video(self):
        asked, info = self.read("fr")
        self.assertEqual((asked, info["n"]), (["en", "fr"], 2))

    def test_no_second_reading_when_same_language(self):
        self.assertEqual(self.read("fr", app="fr")[0], ["fr"])

    def test_chosen_voice_is_kept(self):
        asked, info = self.read("fr", choice="es")
        self.assertEqual((asked, info["cinevo_voice"]), (["es"], "es"))

    def test_other_sites_unchanged(self):
        self.assertEqual(self.read("fr", platform="tiktok")[0], [""])

    def test_header(self):
        self.assertTrue(voices.headers("fr")["Accept-Language"].startswith("fr-FR,fr"))


class Labels(unittest.TestCase):
    def choose(self, r1, r2):
        found = voices.label_tracks(ET.fromstring(MPD.format(r1=r1, r2=r2)), tracks())
        return formats.choose(found, "video", original_lang="fr")["audio"]["format_id"]

    def test_dubbed_track_avoided(self):
        self.assertEqual(self.choose("main", "dub"), "1")
        self.assertEqual(self.choose("dub", "main"), "2")

    def test_first_track_when_nothing_is_said(self):
        self.assertEqual(self.choose("", ""), "1")

    @unittest.skipUnless(support.REAL_YTDLP, "yt-dlp absent")
    def test_patch_applies_to_the_real_extractor(self):
        voices.prepare()
        self.assertTrue(voices._patched.is_set())


if __name__ == "__main__":
    unittest.main()
