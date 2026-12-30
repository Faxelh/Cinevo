"""Alerte flashs pendant la lecture : la vidéo est examinée en arrière-plan par FFmpeg, en avance sur l'image affichée,
et les passages trouvés sont assombris. Le résultat est gardé : une vidéo n'est examinée qu'une fois."""

import hashlib
import json
import os
import subprocess
import threading

from PySide6.QtCore import QObject, QSettings, Signal

from faxel.core.flashes import FlashFinder, merge

from . import ffmpeg

CHUNK = 20.0
CELLS = 16 * 9
RATE = 30


class FlashGuard(QObject):
    changed = Signal()
    _found = Signal(int, object, bool)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.spans, self.done, self._turn, self._process = [], False, 0, None
        self._found.connect(self._show)

    @staticmethod
    def on():
        return QSettings().value("flashAlert", False, type=bool)

    def flashing(self, seconds):
        return any(start - 0.2 <= seconds <= end for start, end in self.spans)

    def stop(self):
        self._turn += 1
        process, self._process = self._process, None
        if process is not None:
            try:
                process.kill()
            except OSError:
                pass
        self.spans, self.done = [], False

    def _show(self, turn, spans, done):
        if turn == self._turn:
            self.spans, self.done = spans, done
            self.changed.emit()

    @staticmethod
    def _store(path):
        from .engine import cache_dir
        name = hashlib.sha256(f"{os.path.basename(path)}|{os.path.getsize(path)}".encode("utf-8", "replace")).hexdigest()[:24]
        return os.path.join(cache_dir(), "flashs", name + ".json")

    def start(self, path, position):
        """`position` (s) : là où commence la lecture ; on examine d'abord ce qui va être vu."""
        self.stop()
        if not self.on() or not ffmpeg.available():
            return
        turn = self._turn

        def work():
            try:
                store = self._store(path)
                try:
                    with open(store, encoding="utf-8") as file:
                        self._found.emit(turn, [tuple(span) for span in json.load(file)], True)
                    return
                except (OSError, ValueError, TypeError):
                    pass
                length = ffmpeg.probe(path).get("duration") or 0
                if length <= 1:
                    return
                count = int(length / CHUNK) + 1
                first, spans = min(count - 1, int(max(0, position) / CHUNK)), []
                for k in range(count):
                    if turn != self._turn:
                        return
                    start = ((first + k) % count) * CHUNK
                    # Une seconde de plus de chaque côté : un passage à cheval sur deux morceaux n'est pas manqué.
                    spans = merge(spans + self._examine(path, max(0.0, start - 1), min(length, start + CHUNK + 1), turn))
                    self._found.emit(turn, spans, False)
                if turn != self._turn:
                    return
                os.makedirs(os.path.dirname(store), exist_ok=True)
                with open(store, "w", encoding="utf-8") as file:
                    json.dump(spans, file)
                self._found.emit(turn, spans, True)
            except (OSError, RuntimeError, ValueError):       # lecteur fermé, fichier illisible
                pass
        threading.Thread(target=work, daemon=True, name="cinevo-flashs").start()

    def _examine(self, path, start, end, turn):
        flags = ffmpeg._CREATE | (0x4000 if os.name == "nt" else 0)      # priorité basse : la lecture passe avant
        process = subprocess.Popen(
            [ffmpeg.binary(), "-hide_banner", "-nostdin", "-loglevel", "error", "-threads", "2", "-ss", f"{start:.3f}", "-i", path, "-t", f"{end - start:.3f}",
             "-an", "-sn", "-vf", f"fps={RATE},scale=16:9:flags=area,format=gray", "-f", "rawvideo", "-"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, creationflags=flags)
        self._process = process
        finder, frame = FlashFinder(CELLS), 0
        with process:
            while turn == self._turn:
                data = process.stdout.read(CELLS)
                if len(data) < CELLS:
                    break
                finder.feed(start + frame / RATE, data)
                frame += 1
            else:
                process.kill()
        return finder.spans
