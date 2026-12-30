"""Valise de voyage : une sélection proposée pour la durée du trajet. Rien n'est téléchargé ni effacé sans accord."""

import os

from PySide6.QtCore import QSettings, Qt
from PySide6.QtWidgets import QDialog, QHBoxLayout, QLabel, QListWidget, QListWidgetItem, QPushButton, QSpinBox, QVBoxLayout

from .i18n import L
from .util import clock, is_audio, size

ROLE = Qt.ItemDataRole.UserRole


def library_videos(window):
    """Les vidéos de la bibliothèque, sans le Coffre, avec ce qu'il en reste à voir."""
    library = window.engine.library or {}
    hidden = {item.get("filepath") for item in library.get("vault") or []}
    lived = {}
    for event in window.space.journal.events:
        lived[event["path"]] = lived.get(event["path"], 0) + event["seconds"]
    found = []
    for entry in library.get("entries") or []:
        path, length = entry.get("filepath") or "", float(entry.get("duration") or 0)
        if not path or path in hidden or is_audio(entry) or not entry.get("exists", True) or entry.get("is_folder"):
            continue
        position = int(QSettings().value("pos/" + path, 0) or 0) / 1000
        found.append({"path": path, "title": entry.get("title") or os.path.basename(path), "thumbnail": entry.get("thumbnail") or "",
                      "duration": length, "position": position, "watched": not position and length > 0 and lived.get(path, 0) >= length * 0.8})
    return found


class SuitcaseDialog(QDialog):
    def __init__(self, window):
        super().__init__(window)
        self.window_, self.engine, self.free, self._filling = window, window.engine, 0, False
        self.setWindowTitle(L("Valise de voyage"))
        self.resize(660, 680)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(24, 22, 24, 20)
        layout.setSpacing(10)
        row = QHBoxLayout()
        row.addWidget(QLabel(L("Durée du trajet")))
        self.hours, self.minutes = QSpinBox(), QSpinBox()
        self.hours.setRange(0, 24)
        self.hours.setSuffix(" h")
        self.hours.setValue(3)
        self.minutes.setRange(0, 45)
        self.minutes.setSingleStep(15)
        self.minutes.setSuffix(" min")
        self.prepare = QPushButton(L("Préparer ma valise"))
        self.prepare.setObjectName("primary")
        self.prepare.clicked.connect(self._prepare)
        for item in (self.hours, self.minutes, self.prepare):
            row.addWidget(item)
        row.addStretch(1)
        layout.addLayout(row)
        promise = QLabel(L("Cinevo propose, vous décidez : rien n'est téléchargé ni effacé sans votre accord."))
        promise.setObjectName("subtitle")
        layout.addWidget(promise)
        self.summary = QLabel()
        self.summary.setStyleSheet("font-weight:700;")
        layout.addWidget(self.summary)
        self.list = QListWidget()
        self.list.itemChanged.connect(lambda _i: self._paint())
        layout.addWidget(self.list, 1)
        self.look = QPushButton(L("Regarder leur durée et leur taille"))
        self.look.clicked.connect(self._look)
        self.look.hide()
        layout.addWidget(self.look)
        self.go = QPushButton()
        self.go.clicked.connect(self._pack)
        self.go.hide()
        layout.addWidget(self.go)

    @property
    def wanted(self):
        return (self.hours.value() * 60 + self.minutes.value()) * 60

    def _videos(self):
        return library_videos(self.window_)

    def _add(self, text, data, on):
        row = QListWidgetItem(text)
        row.setFlags(Qt.ItemFlag.ItemIsEnabled | Qt.ItemFlag.ItemIsUserCheckable)
        row.setCheckState(Qt.CheckState.Checked if on else Qt.CheckState.Unchecked)
        row.setData(ROLE, data)
        self.list.addItem(row)

    def _head(self, text):
        row = QListWidgetItem(text)
        row.setFlags(Qt.ItemFlag.NoItemFlags)
        self.list.addItem(row)

    def _prepare(self):
        videos = self._videos()

        def done(plan):
            chosen = set(plan.get("chosen") or [])
            self.free, self._filling = plan.get("free") or 0, True
            self.list.clear()
            self._head(L("Déjà sur l'appareil") if videos else L("Aucune vidéo dans la bibliothèque."))
            for video in sorted(videos, key=lambda v: v["path"] not in chosen):
                left = video["duration"] - video["position"] if video["position"] < video["duration"] else video["duration"]
                self._add(f"{video['title']}  ·  {clock(left)}", {"video": video, "duration": left, "size": 0}, video["path"] in chosen)
            waiting = plan.get("waiting") or []
            if waiting:
                self._head(L("À télécharger (mis « Plus tard »)"))
            for job in waiting:
                self._add(job.get("title") or "", {"job": job["id"], "title": job.get("title") or "", "duration": 0, "size": 0}, False)
            self._filling = False
            self.look.setVisible(bool(waiting))
            self.look.setEnabled(True)
            self.go.show()
            self._paint()
        self.engine.call_async("suitcase", done, do="plan", minutes=self.wanted / 60, videos=videos)

    def _rows(self, checked=False):
        rows = [self.list.item(i) for i in range(self.list.count())]
        return [r for r in rows if r.data(ROLE) and (not checked or r.checkState() == Qt.CheckState.Checked)]

    def _paint(self):
        if self._filling:
            return
        chosen = [r.data(ROLE) for r in self._rows(True)]
        total, weight = sum(c["duration"] for c in chosen), sum(c["size"] for c in chosen)
        self.summary.setText(L("Choisi : {total} sur {wanted}  ·  place libre : {free}", total=clock(total), wanted=clock(self.wanted), free=size(self.free)))
        self.summary.setStyleSheet("font-weight:700; color:" + ("#EF4444" if weight > self.free else "#22A06B" if total >= self.wanted else "#D97706") + ";")
        jobs = sum("job" in c for c in chosen)
        self.go.setText(L("Créer la playlist et télécharger {n} vidéo(s)", n=jobs) if jobs else L("Créer la playlist « Voyage »"))
        self.go.setEnabled(bool(chosen))

    def _look(self):
        """Lit seulement les pages des vidéos (quelques Ko), sans rien télécharger."""
        self.look.setEnabled(False)
        rows = {r.data(ROLE)["job"]: r for r in self._rows() if "job" in r.data(ROLE)}
        total = sum(r.data(ROLE)["duration"] for r in self._rows(True))

        def done(result):
            self._filling, chosen = True, set(result.get("chosen") or [])
            for item in result.get("found") or []:
                row = rows.get(item["id"])
                if row is None:
                    continue
                data = dict(row.data(ROLE), duration=item["duration"], size=item["size"])
                row.setData(ROLE, data)
                row.setText(f"{data['title']}  ·  " + (f"{clock(data['duration'])}  ·  {size(data['size'])}" if data["size"] else L("Taille inconnue")))
                row.setCheckState(Qt.CheckState.Checked if item["id"] in chosen else Qt.CheckState.Unchecked)
            self._filling = False
            self.look.hide()
            self._paint()
        self.engine.call_async("suitcase", done, do="look", jobs=list(rows), missing=max(0, self.wanted - total))

    def _pack(self):
        chosen = [r.data(ROLE) for r in self._rows(True)]

        def done(result):
            self.window_.toast(L("Playlist « Voyage » prête : {n} vidéo(s).", n=result.get("added") or 0))
            self.engine.refresh_library()
            self.accept()
        self.engine.call_async("suitcase", done, do="pack", name=L("Voyage"), videos=[c["video"] for c in chosen if "video" in c],
                               jobs=[c["job"] for c in chosen if "job" in c])
