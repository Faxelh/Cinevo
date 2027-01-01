"""Facebook avec un compte connecté : une vidéo publique illisible avec le compte est relue sans lui."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402,F401
from faxel.engine import downloader  # noqa: E402
from faxel.engine.downloader import FaxelError  # noqa: E402

REFUSED = ("ERROR: [facebook] 123: The extractor is attempting impersonation, but none of these impersonate targets "
           "are available: chrome-99")


class FacebookAccount(unittest.TestCase):
    def read(self, platform, error, without="vidéo", cookies="cookies.txt"):
        options, calls = {"cookiefile": cookies} if cookies else {}, []

        def page():
            calls.append("cookiefile" in options)
            if options.get("cookiefile"):
                raise FaxelError(error)
            if isinstance(without, Exception):
                raise without
            return without
        try:
            return downloader._read_page(platform, options, page), calls, options
        except FaxelError as problem:
            return str(problem), calls, options

    def test_read_again_as_a_visitor(self):
        found, calls, options = self.read("facebook", REFUSED)
        self.assertEqual((found, calls, options), ("vidéo", [True, False], {}))

    def test_first_error_is_kept(self):
        found, calls, options = self.read("facebook", REFUSED, without=FaxelError("login"))
        self.assertEqual((found, calls, options), (REFUSED, [True, False], {"cookiefile": "cookies.txt"}))

    def test_others_are_left_alone(self):
        self.assertEqual(self.read("instagram", REFUSED)[1], [True])
        self.assertEqual(self.read("facebook", "timed out")[1], [True])
        self.assertEqual(self.read("facebook", "HTTP Error 429")[1], [True])


if __name__ == "__main__":
    unittest.main()
