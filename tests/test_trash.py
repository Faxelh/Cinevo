"""Corbeille : rien de perdu avant 30 jours, rien d'écrasé, le Coffre à part."""
import os
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))

import support  # noqa: E402,F401
from faxel.core import config, trash  # noqa: E402


class Trash(unittest.TestCase):
    def setUp(self):
        from faxel import bridge
        self.bridge = bridge
        if bridge.S.manager is None:
            root = tempfile.mkdtemp()
            bridge.op_init({"documents": os.path.join(root, "d"), "data": os.path.join(root, "s"), "cache": os.path.join(root, "c")})
        self.name = f"film-{time.time_ns()}"
        self.path = os.path.join(config.DOCUMENTS_DIR, self.name + ".mp4")
        Path(self.path).write_bytes(b"abc")
        bridge.op_trash({"do": "turn", "on": True})
        bridge.op_trash({"do": "empty"})
        bridge.op_trash({"do": "empty", "vault": True})
        bridge._rescan()

    def entry(self, path=None):
        return next((e for e in self.bridge.op_library({})["entries"] if e["filepath"] == (path or self.path)), None)

    def test_delete_then_restore_with_its_lists(self):
        entry = self.entry()
        self.bridge.op_toggle_favorite({"entry": entry})
        self.assertEqual(self.bridge.op_delete({"entry": entry}), {"ok": True, "trashed": True})
        self.assertFalse(os.path.exists(self.path))
        self.bridge._rescan()
        self.assertIsNone(self.entry(), "la corbeille n'apparaît pas dans la bibliothèque")
        state = self.bridge.op_trash({})
        self.assertEqual((state["size"], state["items"][0]["days"], state["items"][0]["title"]), (3, 30, self.name))
        Path(self.path).write_bytes(b"autre")            # le nom a été repris entre-temps
        self.assertTrue(self.bridge.op_trash({"do": "restore", "ids": [state["items"][0]["id"]]})["ok"])
        back = self.path.replace(".mp4", " (2).mp4")
        self.assertEqual((Path(self.path).read_bytes(), Path(back).read_bytes()), (b"autre", b"abc"))
        self.assertEqual(self.entry(back)["date"], entry["date"])
        self.assertIn(back, self.bridge.op_library({})["favorites"])
        self.assertEqual(self.bridge.op_trash({})["items"], [])

    def test_thirty_days(self):
        self.bridge.op_delete({"entry": self.entry()})
        now = time.time()
        self.assertEqual(trash.purge(now + 29.9 * 86400), 0)
        self.assertEqual(trash.purge(now - 99 * 86400), 0, "horloge reculée")
        self.assertEqual(trash.purge(now + 30.1 * 86400), 1)
        self.assertEqual(os.listdir(os.path.join(config.DOCUMENTS_DIR, trash.FOLDER)), [])

    def test_vault_stays_in_the_vault(self):
        hidden = self.bridge.op_vault_add({"entry": self.entry()})["filepath"]
        self.assertTrue(self.bridge.op_delete({"entry": {"filepath": hidden, "title": "secret"}})["trashed"])
        self.assertEqual(self.bridge.op_trash({})["items"], [], "rien ne trahit le Coffre")
        item = self.bridge.op_trash({"vault": True})["items"][0]
        folder = os.path.join(config.DOCUMENTS_DIR, self.bridge.VAULT_FOLDER, trash.FOLDER)
        self.assertEqual(len(os.listdir(folder)), 1)
        self.assertFalse(self.bridge.op_trash({"do": "restore", "ids": [item["id"]]})["ok"], "pas sans le Coffre")
        self.bridge.op_trash({"do": "empty"})
        self.assertEqual(len(os.listdir(folder)), 1)
        self.assertTrue(self.bridge.op_trash({"do": "restore", "ids": [item["id"]], "vault": True})["ok"])
        self.assertTrue(os.path.exists(hidden))
        self.assertIn(hidden, [i["filepath"] for i in self.bridge.op_library({})["vault"]])
        self.assertIsNone(self.entry(hidden), "toujours caché de la bibliothèque")
        # Il peut encore sortir du Coffre vers sa place d'origine.
        kept = next(i for i in self.bridge.op_library({})["vault"] if i["filepath"] == hidden)
        self.assertTrue(self.bridge.op_vault_remove({"item": kept})["ok"])
        self.assertTrue(os.path.exists(self.path))

    def test_off_erases_now(self):
        self.bridge.op_trash({"do": "turn", "on": False})
        self.assertFalse(self.bridge.op_delete({"entry": self.entry()})["trashed"])
        self.assertFalse(os.path.exists(self.path))
        self.assertEqual(self.bridge.op_trash({})["items"], [])

    def test_nothing_lost_when_it_fails(self):
        from unittest import mock
        with mock.patch.object(trash.os, "replace", side_effect=OSError):
            self.assertFalse(self.bridge.op_delete({"entry": self.entry()})["ok"])
        self.assertTrue(os.path.exists(self.path))
        self.assertIsNotNone(self.entry())

    def test_list_only(self):
        self.assertFalse(self.bridge.op_delete({"entry": self.entry(), "delete_file": False})["trashed"])
        self.assertTrue(os.path.exists(self.path))


if __name__ == "__main__":
    unittest.main()
