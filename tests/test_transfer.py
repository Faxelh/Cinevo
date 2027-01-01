"""De téléphone à téléphone : accord du destinataire, code à usage unique, rien du Coffre, aucun fichier piégé."""
import os
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402,F401
from faxel.core import link, qr, transfer  # noqa: E402

ALLOWED = {".mp4", ".m4a"}


def wait(check, seconds=20):
    end = time.time() + seconds
    while time.time() < end:
        if check():
            return True
        time.sleep(0.02)
    return False


class TransferTest(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.links = []
        for name, port in (("Ama", 47715), ("Kofi", 47716)):
            os.makedirs(os.path.join(self.root, name))
            self.links.append(link.Link(os.path.join(self.root, name), name, ports=(47715, 47716)))
        self.sender, self.receiver = (transfer.Transfer(item) for item in self.links)
        self.film = os.path.join(self.root, "film é.mp4")
        self.data = os.urandom(2_500_000)
        Path(self.film).write_bytes(self.data)
        self.inbox = os.path.join(self.root, "reçus")
        os.makedirs(self.inbox)
        self.scan = link.local_address
        link.local_address = lambda: "127.0.0.1"

    def tearDown(self):
        link.local_address = self.scan
        for item in (self.sender, self.receiver):
            item.cancel()
        for item in self.links:
            item.stop()

    def offer(self):
        self.assertTrue(self.sender.offer([{"path": self.film, "title": "Mon film"}]))
        return self.sender.status()["code"]

    def ask(self, code):
        self.receiver.receive(code, self.inbox, ALLOWED)
        return wait(lambda: self.receiver.status()["phase"] in ("asking", "failed"))

    def test_nothing_before_yes_then_everything(self):
        self.offer()
        url = self.sender._url(self.sender._code[0])
        self.assertTrue(self.ask(url))
        state = self.receiver.status()
        self.assertEqual((state["phase"], state["peer"], state["files"]), ("asking", "Ama", [{"title": "Mon film", "size": len(self.data), "photo": False, "audio": False, "app": False, "path": ""}]))
        time.sleep(0.3)
        self.assertEqual((os.listdir(self.inbox), self.sender.status()["done"]), ([], 0), "rien ne part avant l'accord")
        Path(self.inbox, "film é.mp4").write_bytes(b"deja la")
        self.receiver.reply(True)
        self.assertTrue(wait(lambda: self.receiver.status()["phase"] == "done" and self.sender.status()["phase"] == "done"))
        self.assertEqual(Path(self.inbox, "film é (2).mp4").read_bytes(), self.data)
        self.assertEqual(Path(self.inbox, "film é.mp4").read_bytes(), b"deja la")
        self.assertEqual(len(os.listdir(self.inbox)), 2)
        self.assertEqual(self.links[1].peers, {}, "les téléphones ne restent pas associés")

    def test_progress_many_files(self):
        files = []
        for k in range(12):
            path = os.path.join(self.root, f"son {k}.m4a")
            Path(path).write_bytes(os.urandom(300_000 + k))
            files.append({"path": path, "title": f"Son {k}"})
        self.assertTrue(self.sender.offer(files))
        self.assertTrue(self.ask(self.sender._url(self.sender._code[0])))
        self.assertEqual({f["audio"] for f in self.receiver.status()["files"]}, {True})
        self.assertEqual((self.receiver.status()["index"], self.receiver.status()["speed"]), (0, 0))
        self.receiver.reply(True)
        self.assertTrue(wait(lambda: self.receiver.status()["phase"] == "done" and self.sender.status()["phase"] == "done"))
        for side in (self.sender, self.receiver):
            state = side.status()
            self.assertEqual((state["done"], state["index"], state["remaining"]), (state["total"], 12, 0))
            self.assertGreater(state["seconds"], 0)
        self.assertEqual(self.receiver.status()["count"], 12)
        for file in files:
            self.assertEqual(Path(self.inbox, os.path.basename(file["path"])).read_bytes(), Path(file["path"]).read_bytes())

    def test_sending_twice_in_a_row(self):
        for _ in range(2):
            self.assertTrue(self.ask(self.offer()))
            self.receiver.reply(True)
            self.assertTrue(wait(lambda: self.receiver.status()["phase"] == "done" and self.sender.status()["phase"] == "done"))
        self.assertEqual(len(os.listdir(self.inbox)), 2)

    def test_refused(self):
        self.assertTrue(self.ask(self.offer()))
        self.receiver.reply(False)
        self.assertTrue(wait(lambda: self.sender.status()["phase"] == "refused"))
        self.assertEqual(os.listdir(self.inbox), [])

    def test_code_once_and_wrong_code(self):
        code = self.offer()
        wrong = ("A" if code[0] != "A" else "B") + code[1:]
        self.assertTrue(self.ask(wrong))
        self.assertEqual(self.receiver.status()["failure"], "introuvable")
        self.assertEqual(self.sender.status()["phase"], "waiting", "un mauvais code ne brûle pas le bon")
        self.assertTrue(self.ask(code))
        self.assertEqual(self.receiver.status()["phase"], "asking")
        third = transfer.Transfer(link.Link(tempfile.mkdtemp(), "Intrus", ports=(47715, 47716)))
        third.receive(code, self.inbox, ALLOWED)
        self.assertTrue(wait(lambda: third.status()["phase"] == "failed"))
        self.receiver.receive("ABC", self.inbox, ALLOWED)
        self.assertEqual(self.receiver.status()["failure"], "code")

    def test_cancel_leaves_no_half_file(self):
        with open(self.film, "wb") as handle:
            handle.truncate(400 * 1024 * 1024)
        self.assertTrue(self.ask(self.offer()))
        self.receiver.reply(True)
        self.assertTrue(wait(lambda: self.sender.status()["done"] > 0))
        self.sender.cancel()
        self.assertTrue(wait(lambda: self.receiver.status()["phase"] == "failed"))
        self.assertTrue(wait(lambda: os.listdir(self.inbox) == []))

    def test_photos_go_to_their_own_folder(self):
        photo = os.path.join(self.root, "plage.JPG")
        Path(photo).write_bytes(b"\xff\xd8" + os.urandom(5000))
        self.assertTrue(self.sender.offer([{"path": photo, "title": "plage"}, {"path": self.film, "title": "film"}]))
        self.assertEqual([f["photo"] for f in self.sender.status()["files"]], [True, False])
        place = os.path.join(self.root, "photos")
        self.receiver.receive(self.sender.status()["code"], self.inbox, ALLOWED | transfer.PHOTOS, place)
        self.assertTrue(wait(lambda: self.receiver.status()["phase"] == "asking"))
        self.receiver.reply(True)
        self.assertTrue(wait(lambda: self.receiver.status()["phase"] == "done"))
        self.assertEqual((os.listdir(place), os.listdir(self.inbox)), (["plage.JPG"], ["film é.mp4"]))
        self.assertEqual(Path(place, "plage.JPG").read_bytes(), Path(photo).read_bytes())

    def test_android_apps(self):
        app = os.path.join(self.root, "Jeu 1.2.apks")
        Path(app).write_bytes(os.urandom(9000))
        offer = [{"path": app, "title": "Jeu"}, {"path": self.film, "title": "film"}]
        # Un iPhone (sans APPS) refuse, et chacun des deux sait pourquoi.
        self.assertTrue(self.sender.offer(offer))
        self.assertTrue(self.ask(self.sender.status()["code"]))
        self.assertEqual((self.receiver.status()["phase"], self.receiver.status()["failure"]), ("failed", "apps"))
        self.assertTrue(wait(lambda: self.sender.status()["failure"] == "apps"))
        self.assertEqual(os.listdir(self.inbox), [])
        self.assertTrue(self.sender.offer(offer))
        place = os.path.join(self.root, "applications")
        self.receiver.receive(self.sender.status()["code"], self.inbox, ALLOWED | transfer.APPS, None, place)
        self.assertTrue(wait(lambda: self.receiver.status()["phase"] == "asking"))
        self.assertEqual([f["app"] for f in self.receiver.status()["files"]], [True, False])
        self.receiver.reply(True)
        self.assertTrue(wait(lambda: self.receiver.status()["phase"] == "done"))
        self.assertEqual((os.listdir(place), os.listdir(self.inbox)), (["Jeu 1.2.apks"], ["film é.mp4"]))
        self.assertEqual(Path(place, "Jeu 1.2.apks").read_bytes(), Path(app).read_bytes())

    def test_names(self):
        safe = transfer.safe_name
        self.assertEqual(safe("../../Bibliothèque/a.mp4", ALLOWED), "a.mp4")
        self.assertEqual(safe("..\\b.MP4", ALLOWED), "b.MP4")
        self.assertEqual(safe(".caché.mp4", ALLOWED), "caché.mp4")
        self.assertEqual(safe("con.mp4", ALLOWED), "_con.mp4")
        self.assertEqual(safe("a:b?.m4a", ALLOWED), "a b.m4a")
        for bad in ("x.exe", ".mp4", "", "a.mp4/", "a.mp4.sh", None):
            self.assertIsNone(safe(bad, ALLOWED), bad)
        self.assertLessEqual(len(safe("é" * 300 + ".mp4", ALLOWED).encode()), 190)
        for bad in ([], None, [{"name": "a.mp4", "size": -1}], [{"name": "a.mp4", "size": True}], [{"name": "a.sh", "size": 5}], ["x"]):
            with self.assertRaises(link.LinkError):
                self.receiver._listed({"files": bad}, ALLOWED)

    def test_qr(self):
        rows = qr.matrix("faxel://recevoir?c=ABCDEFGHJKLMNPQR&a=192.168.100.200:47615")
        self.assertEqual((len(rows), {len(r) for r in rows}), (33, {33}))
        import hashlib
        self.assertEqual(hashlib.sha256("".join(rows).encode()).hexdigest()[:16], "6d249f48ccbda570", "vérifié avec le lecteur ZXing")
        with self.assertRaises(ValueError):
            qr.matrix("x" * 79)


class Bridge(unittest.TestCase):
    def test_vault_and_unknown_files_are_never_offered(self):
        from faxel import bridge
        from faxel.core import config
        if bridge.S.manager is None:
            root = tempfile.mkdtemp()
            bridge.op_init({"documents": os.path.join(root, "d"), "data": os.path.join(root, "s"), "cache": os.path.join(root, "c")})
        path = os.path.join(config.DOCUMENTS_DIR, "à envoyer.mp4")
        Path(path).write_bytes(b"x")
        bridge._rescan()
        try:
            state = bridge.op_transfer({"do": "offer", "paths": [path, "/etc/passwd"]})
            self.assertEqual((state["phase"], [(f["title"], f["size"]) for f in state["files"]], len(state["qr"])), ("waiting", [("à envoyer", 1)], 33))
            self.assertEqual(state["skipped"], 1, "le fichier écarté est compté, pas caché")
            bridge.op_transfer({"do": "cancel"})
            entry = next(e for e in bridge.op_library({})["entries"] if e["filepath"] == path)
            hidden = bridge.op_vault_add({"entry": entry})["filepath"]
            state = bridge.op_transfer({"do": "offer", "paths": [hidden, path]})
            self.assertEqual((state["phase"], state["failure"], state["skipped"], state["files"]), ("failed", "fichiers", 2, []))
            self.assertIsNone(bridge.S.link._server, "plus rien n'écoute")
            # Photos choisies une par une : seuls les bons types, et jamais le Coffre.
            folder = bridge.op_transfer({"do": "place"})["folder"]
            photo = os.path.join(folder, "a.jpg")
            Path(photo).write_bytes(b"x")
            state = bridge.op_transfer({"do": "offer", "picked": [photo, hidden, "/etc/passwd", "a.jpg"], "asked": 5})
            self.assertEqual((state["phase"], [f["title"] for f in state["files"]], state["skipped"]), ("waiting", ["a.jpg"], 4))
            bridge.op_transfer({"do": "cancel"})
            self.assertFalse(os.path.exists(folder), "les copies sont effacées")
        finally:
            bridge.op_transfer({"do": "cancel"})


if __name__ == "__main__":
    unittest.main()
