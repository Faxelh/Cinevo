"""Journal de lecture (ce qui a été lu, quand, combien de temps) et notes personnelles sur les vidéos et les morceaux.
Tout reste sur l'ordinateur. Même calcul que PlayJournal.swift et PlayJournal.kt."""

import datetime
import json
import os
import time

from PySide6.QtCore import QObject, QSettings, Signal

MOST = 400


class PlayJournal:
    def __init__(self):
        self.events = []         # du plus récent au plus ancien : {"path", "title", "video", "start", "seconds"}
        self.days = {}           # « 2026-12-25 » → {"video": s, "audio": s}
        self.video = self.audio = 0.0
        self._last = 0.0

    def touch(self, path, title, video, now, day):
        """Appelé régulièrement pendant la lecture (au moins toutes les cinq secondes)."""
        gap, current = now - self._last, self.events[0] if self.events else None
        if current and current["path"] == path and 0 <= gap < 1800 and self._last > 0:
            if gap < 1:
                return
            self._last = now
            if gap > 6:                      # une pause : elle ne compte pas
                return
            kind = "video" if video else "audio"
            current["seconds"] += gap
            self.days.setdefault(day, {"video": 0.0, "audio": 0.0})[kind] += gap
            setattr(self, kind, getattr(self, kind) + gap)
            return
        if current and current["seconds"] < 8:       # un morceau passé tout de suite n'est pas « écouté »
            self.events.pop(0)
        self.events.insert(0, {"path": path, "title": title, "video": video, "start": now, "seconds": 0.0})
        del self.events[MOST:]
        for key in sorted(self.days)[:max(0, len(self.days) - MOST)]:
            del self.days[key]
        self._last = now

    def top(self, count, video=None):
        """Titres les plus lus : [(chemin, titre, secondes)]."""
        sums = {}
        for event in self.events:
            if video is None or event["video"] == video:
                known = sums.setdefault(event["path"], [event["title"], 0.0, len(sums)])
                known[1] += event["seconds"]
        best = sorted((item for item in sums.items() if item[1][1] >= 8), key=lambda item: (-item[1][1], item[1][2]))
        return [(path, title, seconds) for path, (title, seconds, _order) in best[:count]]

    def streak(self, recent):
        """Jours d'affilée avec au moins une minute de lecture. `recent` : les jours, d'aujourd'hui en remontant."""
        count = 0
        for k, day in enumerate(recent):
            if sum(self.days.get(day, {}).values()) >= 60:
                count += 1
            elif k > 0:                      # aujourd'hui n'est pas fini
                break
        return count


def recent_days(count=400):
    today = datetime.date.today()
    return [(today - datetime.timedelta(days=k)).isoformat() for k in range(count)]


class Space(QObject):
    """« Mon espace » : journal de lecture et notes, gardés dans deux petits fichiers."""
    changed = Signal()

    def __init__(self, folder):
        super().__init__()
        self.folder = folder
        self.journal = PlayJournal()
        self.reviews = {}                    # chemin → {"title", "stars", "text", "date"}
        self._saved = 0.0
        data = self._read("journal.json")
        if isinstance(data, dict):
            self.journal.events = [e for e in data.get("events", []) if isinstance(e, dict) and "path" in e and "seconds" in e]
            self.journal.days = data.get("days", {})
            self.journal.video, self.journal.audio = data.get("video", 0.0), data.get("audio", 0.0)
        data = self._read("notes.json")
        if isinstance(data, dict):
            self.reviews = data

    @property
    def enabled(self):
        return QSettings().value("keepHistory", True, type=bool)

    def _read(self, name):
        try:
            with open(os.path.join(self.folder, name), encoding="utf-8") as file:
                return json.load(file)
        except (OSError, ValueError):
            return None

    def _write(self, name, data):
        try:
            os.makedirs(self.folder, exist_ok=True)
            path = os.path.join(self.folder, name)
            with open(path + ".tmp", "w", encoding="utf-8") as file:
                json.dump(data, file, ensure_ascii=False)
            os.replace(path + ".tmp", path)          # jamais de fichier à moitié écrit
        except OSError:
            pass

    def played(self, path, title, video):
        # Le Coffre ne laisse aucune trace, et une vidéo en ligne n'est pas dans la bibliothèque.
        if not path or not self.enabled or ".coffre" in path or "://" in path:
            return
        now = time.time()
        self.journal.touch(path, title, video, now, datetime.date.today().isoformat())
        if now - self._saved > 20:
            self.save()

    def save(self):
        self._saved = time.time()
        j = self.journal
        self._write("journal.json", {"events": j.events, "days": j.days, "video": j.video, "audio": j.audio})

    def forget(self, event):
        if event in self.journal.events:
            self.journal.events.remove(event)
            self.save()
            self.changed.emit()

    def clear(self):
        self.journal = PlayJournal()
        self.save()
        self.changed.emit()

    def review(self, path, title, stars, text):
        """Zéro étoile et aucun texte : la note est retirée."""
        if stars or text.strip():
            self.reviews[path] = {"title": title, "stars": stars, "text": text.strip(), "date": time.time()}
        else:
            self.reviews.pop(path, None)
        self._write("notes.json", self.reviews)
        self.changed.emit()
