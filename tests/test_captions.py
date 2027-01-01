"""Sous-titres : deux langues ensemble, langues d'Asie, et copie de la vidéo avec sous-titres dedans (AirPlay)."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402
from faxel.core import captions, mp4mux  # noqa: E402


class Captions(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp()
        self.video = os.path.join(self.folder, "Film.mp4")
        shutil.copy(support.fixture("av_plain.mp4"), self.video)

    def put(self, name, text, encoding="utf-8"):
        path = os.path.join(self.folder, name)
        Path(path).write_bytes(text.encode(encoding))
        return path

    def test_two_languages(self):
        first = [(0, 2, "Bonjour"), (3, 5, "Ça va ?"), (8, 9, "Seul")]
        second = [(0.1, 1.9, "你好"), (2.95, 4, "你"), (4, 5.1, "好吗？"), (5.2, 7, "Ailleurs")]
        self.assertEqual(captions.together(first, second), [(0, 2, "Bonjour\n你好"), (3, 5, "Ça va ?\n你 好吗？"), (8, 9, "Seul")])

    def test_names_and_languages(self):
        for name, label, language in (("Film.ko.srt", "KO", "ko"), ("Film.es.ia.srt", "es.ia", "es"), ("Film.srt", "SRT", ""), ("Film.Japonais.vtt", "Japonais", "")):
            self.assertEqual((captions.label(name, "Film.mp4"), captions.language(name)), (label, language))

    def test_asian_files(self):
        srt = "1\n00:00:00,500 --> 00:00:01,500\n字幕テスト 자막\n"
        for encoding in ("utf-8", "utf-8-sig", "utf-16"):
            self.assertEqual(captions.read(self.put("Film.ja.srt", srt, encoding)), [(0.5, 1.5, "字幕テスト 자막")])

    def test_cast_offers_them(self):
        from faxel import bridge
        fr, zh = self.put("Film.fr.srt", "1\n00:00:01,000 --> 00:00:02,000\nSalut\n"), self.put("Film.zh.srt", "1\n00:00:01,000 --> 00:00:02,000\n你好\n")
        shown = bridge._cast_subtitles(self.video, {"subtitle": fr, "second": zh, "delay": 0.5}, True)
        self.assertEqual([(s["name"], s["on"]) for s in shown], [("FR + ZH", True), ("FR", False), ("ZH", False)])
        self.assertEqual(shown[0]["cues"], [(1.5, 2.5, "Salut\n你好")])
        self.assertEqual([s["on"] for s in bridge._cast_subtitles(self.video, {"subtitle": None}, True)], [False, False], "sous-titres coupés dans le lecteur")
        self.assertEqual([s["on"] for s in bridge._cast_subtitles(self.video, {}, True)], [True, False])

    @unittest.skipUnless(shutil.which("ffprobe"), "ffprobe absent")
    def test_subtitles_inside_the_video(self):
        out = os.path.join(self.folder, "tv.mp4")
        mp4mux.with_subtitles(self.video, [([(0.2, 0.6, "Ça\n你好"), (0.7, 1.0, "Fin")], "fra")], out)
        probe = json.loads(subprocess.run(["ffprobe", "-v", "error", "-show_streams", "-of", "json", out], capture_output=True, text=True, check=True).stdout)
        kinds = [(s["codec_type"], s["codec_name"]) for s in probe["streams"]]
        self.assertEqual(kinds[-1], ("subtitle", "mov_text"))
        self.assertEqual(sorted(k for k, _ in kinds), ["audio", "subtitle", "video"])
        self.assertEqual(probe["streams"][-1]["tags"]["language"], "fra")
        if shutil.which("ffmpeg"):
            srt = subprocess.run(["ffmpeg", "-v", "error", "-i", out, "-map", "0:s", "-f", "srt", "-"], capture_output=True, check=True)
            self.assertEqual(srt.stderr, b"")
            self.assertEqual(captions.parse(srt.stdout.decode("utf-8")), [(0.2, 0.6, "Ça\n你好"), (0.7, 1.0, "Fin")])
            self.assertEqual(subprocess.run(["ffmpeg", "-v", "error", "-i", out, "-f", "null", "-"], capture_output=True, check=True).stderr, b"")
        self.assertEqual(sorted(os.listdir(self.folder)), ["Film.mp4", "tv.mp4"])

    def test_airplay_copy(self):
        from faxel import bridge
        from faxel.core import config
        config.CACHE_DIR = config.CACHE_DIR or tempfile.mkdtemp()
        fr = self.put("Film.fr.srt", "1\n00:00:00,200 --> 00:00:00,900\nSalut\n")
        made = bridge.op_airplay({"path": self.video, "subtitle": fr})
        self.assertTrue(os.path.isfile(made["path"]), made)
        bridge.op_airplay({"do": "clear"})
        self.assertFalse(os.path.exists(made["path"]))
        self.assertEqual(bridge.op_airplay({"path": self.video, "subtitle": ""}), {"error": "vide"})


if __name__ == "__main__":
    unittest.main()
