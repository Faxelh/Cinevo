"""Lien entre appareils : association, chiffrement, refus, et reprise partout."""
import hashlib
import hmac
import os
import socket
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402,F401
from faxel.core import link  # noqa: E402


def free_ports(count):
    socks = [socket.socket() for _ in range(count)]
    for sock in socks:
        sock.bind(("127.0.0.1", 0))
    ports = tuple(sock.getsockname()[1] for sock in socks)
    for sock in socks:
        sock.close()
    return ports


class Pair(unittest.TestCase):
    def setUp(self):
        self.address, link.local_address = link.local_address, lambda: "127.0.0.1"
        self.ports = free_ports(3)
        self.links = []
        self.pc, self.phone = self.new("PC"), self.new("iPhone")

    def tearDown(self):
        link.local_address = self.address
        for item in self.links:
            item.stop()

    def new(self, name, folder=None):
        item = link.Link(folder or tempfile.mkdtemp(), name, self.ports)
        self.links.append(item)
        return item

    def pair(self, a=None, b=None):
        a, b = a or self.pc, b or self.phone
        a.configure(on=True)
        self.assertTrue(a.show_code())
        return b.join(a.status()["code"].lower().replace("-", " "))

    def test_pairing_then_resume_everywhere(self):
        self.assertEqual(self.pair(), "PC")
        self.assertEqual([p["name"] for p in self.pc.status()["peers"]], ["iPhone"])
        self.assertEqual(self.pc.peers[self.phone.id]["key"], self.phone.peers[self.pc.id]["key"])
        self.assertEqual(self.pc.status()["code"], "", "le code ne sert qu'une fois")
        self.phone.mark("/var/Films/L'Été Noir (2) 720p.mp4", 1200, 5400, "fr", "en")
        self.assertEqual(self.phone.sync(), 1)
        found = self.pc.newer(r"D:\Vidéos\l'ete noir.mkv", 5401, 0)
        self.assertEqual((found["position"], found["name"], found["audio"], found["subtitles"]), (1200.0, "iPhone", "fr", "en"))
        self.assertIsNone(self.phone.newer("L'Été Noir.mp4", 5400, 0), "pas de reprise depuis soi-même")
        self.assertIsNone(self.pc.newer("l'ete noir.mkv", 3000, 0), "autre durée : autre vidéo")
        self.assertIsNone(self.pc.newer("l'ete noir.mkv", 5400, time.time() + 100), "le PC est allé plus loin depuis")

    def test_the_newest_wins_both_ways(self):
        self.pair()
        now = time.time()
        self.phone.mark("Film.mp4", 100, 5000, now=now - 50)
        self.pc.mark("Film.mp4", 900, 5000, now=now - 10)
        self.phone.sync()
        self.assertEqual(self.phone.newer("Film.mp4", 5000, now - 50)["position"], 900)
        self.assertIsNone(self.pc.newer("Film.mp4", 5000, 0))

    def test_wrong_code_and_expired_code(self):
        self.pc.configure(on=True)
        self.pc.show_code()
        with self.assertRaises(link.LinkError):
            self.phone.join("AAAA-BBBB-CCCC-DDDD")
        with self.assertRaises(link.LinkError):
            self.phone.join("trop court")
        self.assertTrue(self.pc.status()["code"], "un mauvais essai ne consomme pas le code")
        code = self.pc.status()["code"]
        self.pc._code = (self.pc._code[0], time.time() - 1)
        with self.assertRaises(link.LinkError):
            self.phone.join(code)
        self.assertEqual((self.pc.peers, self.phone.peers), ({}, {}))

    def test_unknown_and_forgotten_devices_are_refused(self):
        self.pair()
        self.pc.forget(self.phone.id)
        self.phone.mark("Secret.mp4", 500, 5000)
        self.assertEqual(self.phone.sync(), 0)
        self.assertEqual(self.pc.marks, {})
        thief = self.new("Voleur")
        thief.on, thief.peers = True, {self.pc.id: {"name": "PC", "key": "00" * 32, "address": "127.0.0.1"}}
        self.assertEqual(thief.sync(), 0)

    def test_turned_off_means_silent(self):
        self.pair()
        self.pc.configure(on=False)
        self.assertFalse(self.pc.listen())
        self.phone.mark("Film.mp4", 500, 5000)
        self.assertEqual(self.phone.sync(), 0)

    def test_survives_restart(self):
        folder = tempfile.mkdtemp()
        tablet = self.new("Tablette", folder)
        self.pair(self.pc, tablet)
        tablet.mark("Film.mp4", 700, 5000)
        again = self.new("Tablette", folder)
        self.assertEqual((again.id, again.on, again.sync()), (tablet.id, True, 1))
        self.assertEqual(self.pc.newer("Film.mp4", 5000, 0)["position"], 700)

    def test_nothing_readable_on_the_wire(self):
        """Tout ce qui passe est écouté : ni titre, ni nom, ni code ; et rejouer la conversation ne marche pas."""
        self.pair()
        seen = []
        real = link.read

        def spy(sock, size):
            data = real(sock, size)
            seen.append(data)
            return data
        link.read = spy
        try:
            self.phone.mark("Titre Tres Reconnaissable.mp4", 42, 5000)
            self.phone.sync()
        finally:
            link.read = real
        wire = b"".join(seen).lower()
        self.assertGreater(len(wire), 200)
        for word in (b"titre", b"reconnaissable", b"iphone", b"sync", b"marks"):
            self.assertNotIn(word, wire)

    def test_damaged_data_never_crashes(self):
        self.pair()
        self.pc._on_sync("x", {"marks": {"a": 3, "b": {"position": "z"}, "c": {"position": 1, "date": float("nan")}, "": {"position": 1, "date": 1}}}, None)
        self.assertEqual(self.pc.marks, {})
        self.pc._on_sync("x", {"marks": {"film": {"position": 5, "date": time.time() + 9e8}}}, None)
        self.assertLess(self.pc.marks["film"]["date"], time.time() + 61, "une horloge déréglée ne bloque pas les autres")
        port = self.pc._server.getsockname()[1]
        for junk in (b"", b"GET / HTTP/1.1\r\n\r\n", os.urandom(33), b"P" + bytes.fromhex(self.phone.id) + os.urandom(16) + b"\x00\x00\x00\x40" + os.urandom(64)):
            with socket.create_connection(("127.0.0.1", port), timeout=2) as sock:
                sock.sendall(junk)
        self.phone.mark("Film.mp4", 1, 5000)
        self.assertEqual(self.phone.sync(), 1, "l'appareil répond encore")


class Bridge(unittest.TestCase):
    def test_vault_never_leaves(self):
        from faxel import bridge

        class Lists:
            @staticmethod
            def vault_paths():
                return {"/films/prive.mp4"}
        saved, bridge.S.playlists, bridge.S.link = bridge.S.playlists, Lists, link.Link(tempfile.mkdtemp())
        try:
            bridge.op_link({"do": "set", "on": True})
            for path in ("/films/prive.mp4", "/films/.coffre/a.mp4", "https://x.y/v.mp4", ""):
                bridge.op_link({"do": "mark", "path": path, "position": 50, "duration": 5000})
            self.assertEqual(bridge.S.link.marks, {})
            bridge.op_link({"do": "mark", "path": "/films/a.mp4", "position": 50, "duration": 5000})
            self.assertEqual(list(bridge.S.link.marks), ["a"])
            bridge.S.link.marks["prive"] = {"position": 1, "duration": 5000, "date": time.time() + 9, "from": "x"}
            self.assertIsNone(bridge.op_link({"do": "newer", "path": "/films/prive.mp4", "duration": 5000})["mark"])
        finally:
            bridge.S.link.stop()
            bridge.S.playlists, bridge.S.link = saved, None


class Crypto(unittest.TestCase):
    def test_hkdf_vector(self):
        """RFC 5869, premier exemple (32 premiers octets)."""
        secret, salt, info = b"\x0b" * 22, bytes(range(13)), bytes(range(0xf0, 0xfa))
        head = hmac.new(salt, secret, hashlib.sha256).digest()
        self.assertEqual(hmac.new(head, info + b"\x01", hashlib.sha256).hexdigest(), "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf")

    def test_changed_message_is_refused(self):
        sealed = link.Box(b"k" * 32, "a").seal(b"bonjour")
        self.assertEqual(link.Box(b"k" * 32, "a").open(sealed), b"bonjour")
        for i in range(len(sealed)):
            with self.assertRaises(link.LinkError):
                link.Box(b"k" * 32, "a").open(sealed[:i] + bytes([sealed[i] ^ 1]) + sealed[i + 1:])
        box = link.Box(b"k" * 32, "a")
        box.open(sealed)
        with self.assertRaises(link.LinkError):
            box.open(sealed)                    # rejoué

    def test_same_text_never_looks_the_same(self):
        box = link.Box(b"k" * 32, "a")
        self.assertNotEqual(box.seal(b"x" * 64)[:64], box.seal(b"x" * 64)[:64])

    def test_names(self):
        self.assertEqual(link.video_key("/a/Été_2024 (1080p).mp4"), link.video_key("ete 2024.MKV"))
        self.assertNotEqual(link.video_key("Série S01E01.mp4"), link.video_key("Série S01E02.mp4"))


if __name__ == "__main__":
    unittest.main()
