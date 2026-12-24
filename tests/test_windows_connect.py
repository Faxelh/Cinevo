"""Cinevo Windows : Cinevo Connect (téléphone ↔ PC) et vérification des mises à jour."""
import http.client
import json
import os
import sys
import tempfile
import types
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "windows"))
try:
    from cinevo_win import connect, updates
except ImportError:      # PySide6 absent (tests Android / iPhone)
    connect = None


@unittest.skipIf(connect is None, "PySide6 absent")
class ConnectTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.video = os.path.join(self.folder.name, "Été.mp4")
        self.secret = os.path.join(self.folder.name, "coffre.mp4")
        for path in (self.video, self.secret):
            with open(path, "wb") as handle:
                handle.write(bytes(range(256)) * 40)
        entries = [{"filepath": p, "title": os.path.basename(p), "media_type": "video"} for p in (self.video, self.secret)]
        engine = types.SimpleNamespace(library={"entries": entries, "vault": [{"filepath": self.secret}]})
        self.link = connect.Connect(engine)
        self.links = []
        from PySide6.QtCore import Qt
        self.link.received.connect(lambda url, media: self.links.append((url, media)), Qt.ConnectionType.DirectConnection)
        self.link.start()
        self.root = "/" + self.link.token + "/"

    def tearDown(self):
        self.link.stop()
        self.folder.cleanup()

    def ask(self, path, method="GET", body=None, headers=None):
        client = http.client.HTTPConnection("127.0.0.1", self.link.server.server_address[1], timeout=5)
        client.request(method, path, body, headers or {})
        reply = client.getresponse()
        data = reply.read()
        client.close()
        return reply, data

    def test_wrong_code_shows_nothing(self):
        for path in ("/", "/list", "/x/list", "/" + self.link.token[:-1] + "/list", "/%C3%A9/"):
            self.assertEqual(self.ask(path)[0].status, 404, path)

    def test_list_hides_vault_and_paths(self):
        reply, data = self.ask(self.root + "list")
        self.assertEqual([e["title"] for e in json.loads(data)], ["Été.mp4"])
        self.assertNotIn(self.folder.name.encode(), data)

    def test_vault_and_foreign_paths_refused(self):
        ident = self.link._ident(self.secret, self.link.token)
        for path in ("file/" + ident, "file/../../etc/passwd", "file/" + self.secret):
            self.assertEqual(self.ask(self.root + path)[0].status, 404)

    def test_ranges(self):
        path = self.root + "file/" + self.link._ident(self.video, self.link.token)
        reply, data = self.ask(path)
        self.assertEqual((reply.status, len(data)), (200, 10240))
        reply, data = self.ask(path, headers={"Range": "bytes=0-1"})
        self.assertEqual((reply.status, data, reply.getheader("Content-Range")), (206, b"\x00\x01", "bytes 0-1/10240"))
        self.assertEqual(self.ask(path, headers={"Range": "bytes=-3"})[1], b"\xfd\xfe\xff")
        self.assertEqual(self.ask(path, headers={"Range": "bytes=99999-"})[0].status, 416)
        self.assertIn("%C3%89t%C3%A9.mp4", self.ask(path + "?dl")[0].getheader("Content-Disposition"))

    def test_send(self):
        send = lambda value: self.ask(self.root + "send", "POST", value)[0].status  # noqa: E731
        self.assertEqual(send(json.dumps({"url": "Regarde https://youtu.be/abc !", "media": "audio"})), 200)
        self.assertEqual(self.links, [("https://youtu.be/abc", "audio")])
        for bad in ('{"url":"file:///etc/passwd"}', "[]", "nul", "x" * 9000):
            self.assertEqual(send(bad), 400)
        self.assertEqual(len(self.links), 1)

    def test_stop_changes_code(self):
        old = self.link.token
        self.link.stop()
        self.link.start()
        self.assertNotEqual(old, self.link.token)
        self.assertEqual(self.ask("/" + old + "/list")[0].status, 404)

    def test_only_local_network(self):
        self.assertTrue(all(map(connect.is_local, ("192.168.1.20", "10.0.0.4", "127.0.0.1"))))
        self.assertFalse(any(map(connect.is_local, ("8.8.8.8", "91.12.3.4", "n'importe"))))


@unittest.skipIf(connect is None, "PySide6 absent")
class GenuineUpdateTest(unittest.TestCase):
    def test_checks(self):
        self.assertTrue(updates.trusted("https://github.com/Faxelh/Cinevo/releases/download/windows-9/Cinevo-Setup.exe"))
        self.assertFalse(updates.trusted("https://github.com.evil.test/Faxelh/Cinevo/releases/download/x.exe"))
        self.assertTrue(updates.genuine(5, "ab", 5, "sha256:AB"))
        self.assertTrue(updates.genuine(5, "ab", 5, ""))
        self.assertFalse(updates.genuine(4, "ab", 5, "sha256:ab"))
        self.assertFalse(updates.genuine(5, "cd", 5, "sha256:ab"))


if __name__ == "__main__":
    unittest.main()
