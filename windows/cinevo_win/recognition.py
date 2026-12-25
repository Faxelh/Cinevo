"""Bibliothèque de reconnaissance : chaque morceau de Cinevo est « écouté » une fois, puis reconnu en quelques secondes,
au micro ou dans une vidéo, même sans Internet. Même fonctionnement que sur iPhone et Android (SoundStore) :

- manifest.tsv : une ligne par morceau, ajoutée dès qu'il est écouté (fermer Cinevo ne fait rien perdre) ;
- songs/<n>.npy : empreintes des derniers morceaux ;
- index-<g>.npy : toutes les autres, réunies et triées, lues sur le disque."""

import os
import shutil
import threading
import time

import numpy as np
from PySide6.QtCore import QObject, Signal

from . import ffmpeg, fingerprint
from .util import is_audio

MERGE = 25
MAX_VIDEO = 600       # au-delà de dix minutes, une vidéo n'est pas un clip
LISTEN = 420


def _clean(text):
    return str(text or "").replace("\t", " ").replace("\n", " ").replace("\r", " ")


class SoundStore:
    def __init__(self, folder):
        self.folder = folder
        self.lock = threading.RLock()
        self.items = {}          # numéro -> (chemin, titre, taille)
        self.fresh = {}          # numéro -> empreintes pas encore réunies
        self.big = np.zeros(0, dtype=np.int64)
        self.recent = self.big
        self.generation = 0
        self.next = 1
        self._load()

    def _song(self, number):
        return os.path.join(self.folder, "songs", f"{number}.npy")

    def _index(self, generation):
        return os.path.join(self.folder, f"index-{generation}.npy")

    @property
    def _manifest(self):
        return os.path.join(self.folder, "manifest.tsv")

    def _load(self):
        os.makedirs(os.path.join(self.folder, "songs"), exist_ok=True)
        try:
            with open(self._manifest, encoding="utf-8") as handle:
                text = handle.read()
        except (OSError, ValueError):
            return
        if text and not text.endswith("\n"):
            self._append("")         # Cinevo fermé au milieu d'une écriture : on termine la ligne
        waiting = set()
        for line in text.split("\n"):
            f = line.split("\t")
            if len(f) < 2 or not f[1].isdigit():
                continue
            number = int(f[1])
            if f[0] == "=":
                self.next, self.generation = max(self.next, number), int(f[2])
                continue
            if f[0] in "+*" and len(f) >= 6 and f[5] == ".":
                self.items[number] = (f[3], f[4], int(f[2]))
                if f[0] == "+":
                    waiting.add(number)
            elif f[0] == "-":
                self.items.pop(number, None)
                waiting.discard(number)
            self.next = max(self.next, number + 1)
        if self.generation:
            try:
                self.big = np.load(self._index(self.generation), mmap_mode="r")
            except (OSError, ValueError):
                self.items = {n: i for n, i in self.items.items() if n in waiting}
        for number in waiting:
            try:
                self.fresh[number] = np.load(self._song(number))
            except (OSError, ValueError):
                self.items.pop(number, None)
        self._gather()

    def _gather(self):
        self.recent = np.sort(np.concatenate(list(self.fresh.values()))) if self.fresh else np.zeros(0, dtype=np.int64)

    def _append(self, line):
        with open(self._manifest, "a", encoding="utf-8") as handle:
            handle.write(line + "\n")

    @staticmethod
    def _line(sign, number, item):
        return f"{sign}\t{number}\t{item[2]}\t{_clean(item[0])}\t{_clean(item[1])}\t."

    def known(self):
        with self.lock:
            return dict(self.items)

    def reserve(self):
        with self.lock:
            if self.next > 65000:
                shutil.rmtree(self.folder, ignore_errors=True)
                self.items, self.fresh, self.generation, self.next = {}, {}, 0, 1
                self.big = self.recent = np.zeros(0, dtype=np.int64)
                os.makedirs(os.path.join(self.folder, "songs"), exist_ok=True)
            self.next += 1
            return self.next - 1

    def add(self, number, path, title, size, prints):
        with self.lock:
            for old in [n for n, item in self.items.items() if item[0] == path]:
                self.forget(old)
            item = (path, title, int(size))
            np.save(self._song(number), prints)
            self._append(self._line("+", number, item))
            self.items[number] = item
            self.fresh[number] = prints
            self._gather()
            if len(self.fresh) >= MERGE:
                self.compact()

    def forget(self, number):
        with self.lock:
            if self.items.pop(number, None) is None:
                return
            self._append(f"-\t{number}")
            if self.fresh.pop(number, None) is not None:
                _remove(self._song(number))
                self._gather()

    def compact(self):
        """Réunit tout dans un nouveau fichier ; le manifeste n'est remplacé qu'à la fin."""
        with self.lock:
            if not self.fresh:
                return
            merged = np.concatenate([self.big, self.recent])
            alive = np.zeros(65536, dtype=bool)
            alive[list(self.items)] = True
            merged = np.sort(merged[alive[(merged >> 16) & 0xFFFF]])
            target, draft = self._index(self.generation + 1), self._manifest + ".new"
            try:
                np.save(target, merged)
                with open(draft, "w", encoding="utf-8") as handle:
                    handle.write(f"=\t{self.next}\t{self.generation + 1}\n")
                    handle.writelines(self._line("*", n, item) + "\n" for n, item in self.items.items())
                os.replace(draft, self._manifest)
            except OSError:
                _remove(target)
                return
            old, self.generation = self.generation, self.generation + 1
            self.big = np.load(target, mmap_mode="r")
            for number in self.fresh:
                _remove(self._song(number))
            self.fresh = {}
            self._gather()
            if old:
                _remove(self._index(old))

    def find(self, samples):
        """(chemin, titre, force, début de l'extrait dans le morceau, numéro) ou None."""
        with self.lock:
            hit = fingerprint.search(samples, [self.big, self.recent], self.items.__contains__)
            if not hit:
                return None
            path, title, _size = self.items[hit[0]]
            return path, title, hit[1], hit[2] * fingerprint.FRAME, hit[0]


def _remove(path):
    try:
        os.remove(path)
    except OSError:
        pass              # Windows garde parfois l'ancien fichier ouvert : il sera effacé une autre fois


class SoundLibrary(QObject):
    """Remplit la bibliothèque en arrière-plan. `urgent` : l'onglet est ouvert, on ne fait pas attendre."""
    changed = Signal()

    def __init__(self, engine, folder):
        super().__init__()
        self.engine = engine
        self.folder = folder
        self.urgent = False
        self.running = False
        self.wanted = 0
        self.count = 0
        self.unreadable = set()
        self._store = None
        self._stop = False

    def store(self):
        if self._store is None:
            self._store = SoundStore(self.folder)
        return self._store

    def stop(self):
        self._stop = True

    def refresh(self, entries):
        songs = [e for e in entries or [] if e.get("exists", True) and e.get("filepath") and not e.get("is_folder")
                 and (is_audio(e) or 1 <= (e.get("duration") or 0) <= MAX_VIDEO)]
        self.wanted = len(songs)
        if self.running or not ffmpeg.available():
            return
        self.running, self._stop = True, False
        songs.sort(key=lambda e: not is_audio(e))
        threading.Thread(target=self._fill, args=(songs,), daemon=True, name="cinevo-reconnaissance").start()

    def _fill(self, songs):
        try:
            store = self.store()
            known = {item[0]: (number, item[2]) for number, item in store.known().items()}
            paths = {e["filepath"] for e in songs}
            for path, (number, _size) in known.items():
                if path not in paths:
                    store.forget(number)
            self._publish()
            for entry in songs:
                path = entry["filepath"]
                try:
                    size = os.path.getsize(path)
                except OSError:
                    continue
                if path in self.unreadable or known.get(path, (0, -1))[1] == size:
                    continue
                if self._stop:
                    return
                samples = ffmpeg.samples(path, seconds=LISTEN)
                number = store.reserve()
                prints = fingerprint.of_song(samples, number) if len(samples) > fingerprint.RATE * 5 else ()
                if len(prints):
                    store.add(number, path, entry.get("title") or os.path.basename(path), size, prints)
                else:
                    self.unreadable.add(path)
                self._publish()
                if not self.urgent:
                    time.sleep(1.5)
        except OSError:
            pass                  # disque plein ou dossier interdit : la reconnaissance reste telle quelle
        finally:
            self.running = False
            self.changed.emit()

    def _publish(self):
        self.count = len(self.store().known())
        self.changed.emit()

    def find(self, samples):
        return self.store().find(samples)
