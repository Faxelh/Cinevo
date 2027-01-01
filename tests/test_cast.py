"""Diffusion Google Cast : une TV d'essai parle le vrai protocole (TLS et messages), et vient chercher les fichiers."""
import json
import os
import socket
import ssl
import struct
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402
from faxel.core import cast, link  # noqa: E402


def wait(check, seconds=10):
    end = time.time() + seconds
    while time.time() < end:
        if check():
            return True
        time.sleep(0.02)
    return False


class Tv:
    """Le strict nécessaire d'un Chromecast."""

    def __init__(self, refuse=False):
        self.refuse, self.orders, self.load, self.pongs = refuse, [], None, 0
        self.media = {"mediaSessionId": 7, "playerState": "PLAYING", "currentTime": 0, "repeatMode": "REPEAT_OFF"}
        self.level, self.muted, self.app = 0.5, False, False
        self.server = socket.create_server(("127.0.0.1", 0))
        self.port = self.server.getsockname()[1]
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(support.fixture("cast.pem"))
        self.context, self.sock = context, None
        threading.Thread(target=self.run, daemon=True).start()

    def say(self, namespace, value, source="receiver-0"):
        data = cast.encode(source, "sender-cinevo", namespace, json.dumps(value))
        self.sock.sendall(struct.pack(">I", len(data)) + data)

    def receiver(self, ident=0):
        apps = [{"appId": cast.RECEIVER, "transportId": "web-1", "sessionId": "s1"}] if self.app else []
        self.say(cast.CONTROL, {"type": "RECEIVER_STATUS", "requestId": ident, "status": {"volume": {"level": self.level, "muted": self.muted}, "applications": apps}})

    def run(self):
        try:
            raw, _ = self.server.accept()
            self.sock = self.context.wrap_socket(raw, server_side=True)
            self.say(cast.HEARTBEAT, {"type": "PING"})
            while True:
                size = struct.unpack(">I", link.read(self.sock, 4))[0]
                _source, target, namespace, text = cast.decode(link.read(self.sock, size))
                self.answer(target, namespace, json.loads(text))
        except (OSError, link.LinkError):
            pass

    def answer(self, target, namespace, value):
        kind, ident = value["type"], value.get("requestId")
        if kind == "PONG":
            self.pongs += 1
        elif namespace == cast.CONTROL:
            if kind == "LAUNCH":
                self.app = True
            elif kind == "SET_VOLUME":
                self.level, self.muted = value["volume"].get("level", self.level), value["volume"].get("muted", self.muted)
            elif kind == "STOP":
                self.orders.append("STOP")
            self.receiver(ident)
        elif namespace == cast.MEDIA:
            assert target == "web-1"
            if kind == "QUEUE_LOAD":
                if self.refuse:
                    return self.say(namespace, {"type": "LOAD_FAILED", "requestId": ident}, "web-1")
                self.load = value
                first = value["items"][value["startIndex"]]
                self.media.update(currentItemId=11 + value["startIndex"], currentTime=value["currentTime"], repeatMode=value["repeatMode"],
                                  media={**first["media"], "duration": 60}, activeTrackIds=first["activeTrackIds"])
            elif kind == "QUEUE_GET_ITEM_IDS":
                return self.say(namespace, {"type": "QUEUE_ITEM_IDS", "requestId": ident, "itemIds": [11 + n for n in range(len(self.load["items"]))]}, "web-1")
            else:
                self.orders.append({k: v for k, v in value.items() if k not in ("requestId", "mediaSessionId")})
                assert value["mediaSessionId"] == 7
                if kind == "EDIT_TRACKS_INFO":
                    self.media["activeTrackIds"] = value["activeTrackIds"]
                if kind == "PAUSE":
                    self.media["playerState"] = "PAUSED"
                if value.get("currentItemId"):
                    self.media["currentItemId"] = value["currentItemId"]
            self.say(namespace, {"type": "MEDIA_STATUS", "requestId": ident, "status": [self.media]}, "web-1")
        return None


class CastTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp()
        self.films = []
        for n in range(3):
            path = os.path.join(self.folder, f"Épisode {n + 1}.mp4")
            Path(path).write_bytes(bytes([n]) * 5000)
            self.films.append({"path": path, "title": f"Épisode {n + 1}"})
        self.cast = cast.Cast()
        self.addCleanup(self.cast.stop)

    def begin(self, tv, **more):
        self.cast.start("127.0.0.1", "Salon", self.films, port=tv.port, **more)
        self.assertTrue(wait(lambda: self.cast.status()["phase"] in ("casting", "failed")))
        return self.cast.status()

    def test_whole_session(self):
        tv = Tv()
        self.films[1]["subtitles"] = [{"name": "中文", "language": "zh", "cues": [[1, 2.5, "你好 <b>\n안녕"]], "on": True}, {"name": "Français", "language": "fr", "cues": [[1, 2, "Salut"]]}]
        state = self.begin(tv, index=1, position=12.0, repeat="all")
        self.assertEqual((state["phase"], state["name"], state["index"], state["repeat"], state["duration"]), ("casting", "Salon", 1, "all", 60))
        self.assertGreaterEqual(state["position"], 12)
        self.assertEqual([(s["name"], s["on"]) for s in state["subtitles"]], [("中文", True), ("Français", False)])
        self.assertTrue(wait(lambda: tv.pongs))

        # La TV vient chercher la vidéo, par morceaux, et les sous-titres avec l'accord qu'elle exige.
        media = tv.load["items"][1]["media"]
        with urllib.request.urlopen(urllib.request.Request(media["contentId"], headers={"Range": "bytes=10-19"})) as answer:
            self.assertEqual((answer.status, answer.read(), answer.headers["Content-Range"]), (206, b"\x01" * 10, "bytes 10-19/5000"))
        with urllib.request.urlopen(media["tracks"][0]["trackContentId"]) as answer:
            text = answer.read().decode("utf-8")
            self.assertEqual(answer.headers["Access-Control-Allow-Origin"], "*")
        self.assertIn("00:00:01.000 --> 00:00:02.500\n你好 &lt;b&gt;\n안녕", text)
        with self.assertRaises(urllib.error.HTTPError):
            urllib.request.urlopen(media["contentId"].rsplit("/", 2)[0] + "/inconnu/v.mp4")

        for what, value in (("pause", None), ("seek", 30), ("volume", 0.8), ("mute", True), ("subtitle", 102), ("subtitle", None), ("next", None), ("jump", 0), ("repeat", "one")):
            self.cast.order(what, value)
        self.assertEqual((round(tv.level, 2), tv.muted), (0.8, True))
        self.assertEqual(tv.orders, [
            {"type": "PAUSE"}, {"type": "SEEK", "currentTime": 30.0, "resumeState": "PLAYBACK_START"}, {"type": "EDIT_TRACKS_INFO", "activeTrackIds": [102]},
            {"type": "EDIT_TRACKS_INFO", "activeTrackIds": []}, {"type": "QUEUE_UPDATE", "jump": 1}, {"type": "QUEUE_UPDATE", "currentItemId": 11},
            {"type": "QUEUE_UPDATE", "repeatMode": "REPEAT_SINGLE"}])
        state = self.cast.status()
        self.assertEqual((state["index"], round(state["volume"], 2), state["muted"]), (0, 0.8, True))
        self.cast.order("remove", 2)
        self.assertEqual([q["title"] for q in self.cast.status()["queue"]], ["Épisode 1", "Épisode 2"])

        self.cast.stop()
        self.assertTrue(wait(lambda: "STOP" in tv.orders))
        self.assertEqual(self.cast.status()["phase"], "idle")

        def closed():
            try:
                urllib.request.urlopen(media["contentId"], timeout=1).close()
                return False
            except OSError:
                return True
        self.assertTrue(wait(closed), "les fichiers ne sont plus servis")

    def test_problems_are_named(self):
        self.assertEqual(self.begin(Tv(refuse=True))["failure"], "format")
        tv = Tv()
        self.begin(tv)
        tv.sock.close()
        self.assertTrue(wait(lambda: self.cast.status()["failure"] == "coupé"))
        free = socket.create_server(("127.0.0.1", 0))
        port = free.getsockname()[1]
        free.close()
        self.cast.start("127.0.0.1", "", self.films, port=port)
        self.assertTrue(wait(lambda: self.cast.status()["failure"] == "injoignable"))

    def test_start_never_asks_for_the_device_name(self):
        def slow(*_args):
            raise AssertionError("recherche du nom : plusieurs secondes perdues sur iPhone")
        before, socket.getfqdn = socket.getfqdn, slow
        self.addCleanup(setattr, socket, "getfqdn", before)
        self.assertEqual(self.begin(Tv())["phase"], "casting")

    def test_message_format(self):
        data = cast.encode("a", "b", cast.MEDIA, "é" * 300)
        self.assertEqual(cast.decode(data), ("a", "b", cast.MEDIA, "é" * 300))


class CastBridge(unittest.TestCase):
    def test_vault_is_never_served(self):
        from faxel import bridge
        from faxel.core import config
        if bridge.S.manager is None:
            root = tempfile.mkdtemp()
            bridge.op_init({"documents": os.path.join(root, "d"), "data": os.path.join(root, "s"), "cache": os.path.join(root, "c")})
        path = os.path.join(config.DOCUMENTS_DIR, "secret.mp4")
        Path(path).write_bytes(b"x")
        vault = bridge.S.playlists.ensure_vault()["uid"]
        bridge.S.playlists.add_item(vault, path, title="Secret")
        for items in ([{"path": path}], [{"path": "/etc/passwd"}]):
            self.assertEqual(bridge.op_cast({"do": "start", "host": "127.0.0.1", "items": items})["phase"], "failed")
        good = os.path.join(config.DOCUMENTS_DIR, "bon.mp4")
        Path(good).write_bytes(b"x")
        self.assertEqual(bridge.op_cast({"do": "start", "host": "8.8.8.8", "items": [{"path": good}]})["phase"], "failed")
        self.assertEqual(bridge.op_cast({})["phase"], "idle")


if __name__ == "__main__":
    unittest.main()
