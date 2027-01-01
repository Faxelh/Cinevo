"""Journal de lecture (ce qui a été lu, quand, combien de temps) et notes personnelles sur les vidéos et les morceaux.
Tout reste sur l'ordinateur. Même calcul que PlayJournal.swift et PlayJournal.kt."""

import datetime
import json
import os
import shutil
import time

from PySide6.QtCore import QObject, QSettings, Signal

MOST = 400


class MonthLedger:
    """Les titres lus, mois par mois. L'historique ne garde que les 400 dernières lectures : sans ce relevé,
    le bilan de l'année oublierait les premiers mois. Même calcul que MonthLedger.swift et MonthLedger.kt."""
    TITLES, KEPT = 200, 25

    def __init__(self, months=None):
        self.months = {}         # « 2027-01 » → chemin → {"title", "video", "seconds", "plays"}
        for month, titles in (months if isinstance(months, dict) else {}).items():
            if isinstance(titles, dict):
                self.months[month] = {path: t for path, t in titles.items() if isinstance(t, dict) and "title" in t
                                      and isinstance(t.get("seconds"), (int, float)) and isinstance(t.get("plays"), int)}

    def add(self, month, path, title, video, seconds, play):
        titles = self.months.setdefault(month, {})
        if path not in titles and len(titles) >= self.TITLES:        # mois plein : le moins lu laisse sa place
            del titles[min(titles, key=lambda p: (titles[p]["seconds"], p))]
        item = titles.setdefault(path, {"title": title, "video": video, "seconds": 0.0, "plays": 0})
        item["seconds"] += seconds
        item["plays"] += bool(play)
        if len(self.months) > self.KEPT:
            del self.months[min(self.months)]

    def forget(self, month, path, seconds):
        """Une lecture retirée de l'historique disparaît aussi du bilan."""
        item = self.months.get(month, {}).get(path)
        if item:
            item["seconds"] -= seconds
            item["plays"] -= 1
            if item["plays"] <= 0 or item["seconds"] < 8:
                del self.months[month][path]


def month_of(event):
    return datetime.datetime.fromtimestamp(event["start"]).strftime("%Y-%m")


class PlayJournal:
    def __init__(self):
        self.events = []         # du plus récent au plus ancien : {"path", "title", "video", "start", "seconds"}
        self.days = {}           # « 2026-12-25 » → {"video": s, "audio": s}
        self.video = self.audio = 0.0
        self.ledger = MonthLedger()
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
            before = current["seconds"]
            current["seconds"] += gap
            if before + gap >= 8:            # compté à partir de 8 secondes, comme dans l'historique
                self.ledger.add(day[:7], path, title, video, before + gap if before < 8 else gap, before < 8)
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
            self.journal.ledger = MonthLedger(data.get("months"))
            if "months" not in data:         # premier relevé : avec ce que l'historique sait encore
                for event in self.journal.events:
                    if event["seconds"] >= 8:
                        self.journal.ledger.add(month_of(event), event["path"], event.get("title") or "", bool(event.get("video")), event["seconds"], True)
        data = self._read("notes.json")
        if isinstance(data, dict):
            self.reviews = data

    @property
    def enabled(self):
        return QSettings().value("keepHistory", True, type=bool)

    def _read(self, name):
        """Un fichier abîmé (coupure pendant l'écriture) ne fait rien perdre : la copie de la dernière ouverture reprend."""
        path = os.path.join(self.folder, name)
        for place in (path, path + ".copie"):
            try:
                with open(place, encoding="utf-8") as file:
                    data = json.load(file)
            except (OSError, ValueError):
                continue
            if not isinstance(data, dict):
                continue
            if place == path:
                try:
                    shutil.copyfile(path, path + ".copie")
                except OSError:
                    pass
            return data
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
        self._write("journal.json", {"events": j.events, "days": j.days, "video": j.video, "audio": j.audio, "months": j.ledger.months})

    def forget(self, event):
        if event in self.journal.events:
            self.journal.events.remove(event)
            self.journal.ledger.forget(month_of(event), event["path"], event["seconds"])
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
