"""Téléchargement à plusieurs connexions : exact, repris après une pause, et laissé de côté quand le serveur ne suit pas."""
import http.server
import os
import re
import sys
import tempfile
import threading
import time
import unittest
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402,F401
from faxel.core import fastget  # noqa: E402
from faxel.engine import downloader  # noqa: E402

DATA = os.urandom(20 * 1024 * 1024 + 123)


class Site(http.server.BaseHTTPRequestHandler):
    ranges, pace, most, cut, served, open_ = True, 0, 99, set(), [], 0
    lock = threading.Lock()

    def log_message(self, *_args):
        pass

    def do_GET(self):
        cls = type(self)
        with cls.lock:
            cls.open_ += 1
            busy = cls.open_ > cls.most
        try:
            if busy:
                return self.send_error(503)
            asked = re.match(r"bytes=(\d+)-(\d+)", self.headers.get("Range") or "")
            if not (asked and cls.ranges):
                self.send_response(200)
                self.send_header("Content-Length", str(len(DATA)))
                self.end_headers()
                return None
            a, b = int(asked[1]), min(int(asked[2]), len(DATA) - 1)
            cls.served.append(a)
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {a}-{b}/{len(DATA)}")
            self.send_header("Content-Length", str(b - a + 1))
            self.end_headers()
            if a in cls.cut:
                cls.cut.discard(a)
                self.wfile.write(DATA[a:a + 1000])
                return None
            for at in range(a, b + 1, 1 << 18):
                self.wfile.write(DATA[at:min(at + (1 << 18), b + 1)])
                time.sleep(cls.pace)
        except OSError:
            pass
        finally:
            with cls.lock:
                cls.open_ -= 1
        return None


class FastGet(unittest.TestCase):
    def setUp(self):
        Site.ranges, Site.pace, Site.most, Site.cut, Site.served, Site.open_ = True, 0, 99, set(), [], 0
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.path = os.path.join(tempfile.mkdtemp(), "film.mp4")
        self.got = 0

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def get(self, a, b):
        return urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{self.server.server_port}/", headers={"Range": f"bytes={a}-{b}"}), timeout=10)

    def run_it(self, stop=lambda: False, connections=4):
        def count(_done, _total, new):
            self.got += new
        return fastget.fetch(self.get, self.path, stop, count, connections)

    def test_exact_even_with_a_cut(self):
        Site.cut = {fastget.SEGMENT}
        self.assertTrue(self.run_it())
        self.assertEqual(Path(self.path).read_bytes(), DATA)
        self.assertEqual(os.listdir(os.path.dirname(self.path)), ["film.mp4"])

    def test_faster_than_one_connection(self):
        Site.pace = 0.02
        spent = []
        for connections in (1, 3):
            began = time.monotonic()
            self.assertTrue(self.run_it(connections=connections))
            spent.append(time.monotonic() - began)
        self.assertLess(spent[1], spent[0] * 0.7, spent)

    def test_server_with_few_connections(self):
        Site.most, Site.pace = 2, 0.002
        self.assertTrue(self.run_it())
        self.assertEqual(Path(self.path).read_bytes(), DATA)

    def test_site_without_ranges(self):
        Site.ranges = False
        self.assertFalse(self.run_it())
        self.assertEqual(os.listdir(os.path.dirname(self.path)), [])

    def test_pause_then_resume(self):
        Site.pace = 0.005
        self.assertFalse(self.run_it(stop=lambda: self.got > 14 * 1024 * 1024, connections=2))
        Site.served.clear()
        self.assertTrue(self.run_it())
        self.assertEqual(Path(self.path).read_bytes(), DATA)
        self.assertLess(len([a for a in Site.served if a]), 3, "un morceau déjà reçu n'est pas redemandé")


class LastStep(unittest.TestCase):
    def test_ready_file_is_moved_at_once(self):
        folder = tempfile.mkdtemp()
        source, target = os.path.join(folder, "a.mp4"), os.path.join(folder, "b.mp4")
        from faxel.core import mp4mux
        mp4mux.remux(support.fixture("av_plain.mp4"), source)
        self.assertTrue(downloader._ready(source))
        self.assertFalse(downloader._ready(support.fixture("v_frag.mp4")))
        wanted = Path(source).read_bytes()
        seen = []
        downloader._finalize_single(source, target, lambda: False, lambda kind, _data: seen.append(kind))
        self.assertEqual((Path(target).read_bytes(), seen), (wanted, []))

    def test_no_room_is_said_first(self):
        with self.assertRaises(downloader.FaxelError) as caught:
            downloader._need_room(tempfile.gettempdir(), 1 << 60)
        self.assertEqual(downloader.explain(caught.exception)[1], "disk")

    def test_one_failure_stops_the_other(self):
        def bad(_halted):
            raise downloader.FaxelError("HTTP Error 403")

        def slow(halted):
            while not halted():
                time.sleep(0.01)
            raise downloader.Stop()
        with self.assertRaises(downloader.FaxelError):
            downloader._together([slow, bad], lambda: False)


if __name__ == "__main__":
    unittest.main()
