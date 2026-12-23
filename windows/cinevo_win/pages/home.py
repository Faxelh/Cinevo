"""Accueil : salutation, lien rapide, téléchargements en cours, ajouts récents et chiffres de la bibliothèque."""

import datetime

from PySide6.QtCore import QLocale, Qt
from PySide6.QtGui import QGuiApplication
from PySide6.QtWidgets import (QFrame, QGridLayout, QHBoxLayout, QLabel, QLineEdit, QListWidget,
                               QListWidgetItem, QPushButton, QVBoxLayout, QWidget)

from .. import i18n
from ..i18n import L
from ..util import clock, is_audio, size


class HomePage(QWidget):
    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.engine = window.engine
        self.setObjectName("page")
        layout = QVBoxLayout(self)
        layout.setContentsMargins(28, 22, 28, 16)
        self.date = QLabel("")
        self.date.setObjectName("subtitle")
        self.hello = QLabel("")
        self.hello.setObjectName("title")
        layout.addWidget(self.date)
        layout.addWidget(self.hello)

        quick = QFrame()
        quick.setObjectName("card")
        quick_layout = QHBoxLayout(quick)
        quick_layout.setContentsMargins(14, 12, 14, 12)
        self.link = QLineEdit()
        self.link.setPlaceholderText(L("Collez un lien à télécharger"))
        self.link.returnPressed.connect(self._send)
        paste = QPushButton(L("Coller"))
        paste.clicked.connect(lambda: self.link.setText(QGuiApplication.clipboard().text().strip()))
        go = QPushButton(L("Télécharger"))
        go.setObjectName("primary")
        go.clicked.connect(self._send)
        quick_layout.addWidget(self.link, 1)
        quick_layout.addWidget(paste)
        quick_layout.addWidget(go)
        layout.addWidget(quick)

        self.stats = QGridLayout()
        self.stat_labels = []
        for column in range(4):
            card = QFrame()
            card.setObjectName("card")
            inner = QVBoxLayout(card)
            value = QLabel("—")
            value.setStyleSheet("font-size:24px; font-weight:700;")
            caption = QLabel("")
            caption.setObjectName("subtitle")
            inner.addWidget(value)
            inner.addWidget(caption)
            self.stats.addWidget(card, 0, column)
            self.stat_labels.append((value, caption))
        layout.addLayout(self.stats)

        row = QHBoxLayout()
        left = QVBoxLayout()
        self.active_title = QLabel(L("En cours"))
        self.active_title.setStyleSheet("font-size:17px; font-weight:700;")
        self.active = QListWidget()
        left.addWidget(self.active_title)
        left.addWidget(self.active, 1)
        right = QVBoxLayout()
        recent_title = QLabel(L("Ajouts récents"))
        recent_title.setStyleSheet("font-size:17px; font-weight:700;")
        self.recent = QListWidget()
        self.recent.itemDoubleClicked.connect(self._play_recent)
        right.addWidget(recent_title)
        right.addWidget(self.recent, 1)
        row.addLayout(left, 1)
        row.addLayout(right, 1)
        layout.addLayout(row, 1)
        self.engine.library_changed.connect(lambda _l: self.refresh())
        self.engine.jobs_changed.connect(self._jobs)
        self.refresh()

    def refresh(self):
        now = datetime.datetime.now()
        locale = QLocale(i18n.code())
        self.date.setText(locale.toString(now.date(), "dddd d MMMM").upper())
        hour = now.hour
        self.hello.setText(L("Bonjour") if 5 <= hour < 18 else L("Bonsoir"))
        entries = [e for e in (self.engine.library or {}).get("entries") or [] if e.get("exists")]
        videos = [e for e in entries if not is_audio(e)]
        sounds = [e for e in entries if is_audio(e)]
        total = sum(float(e.get("filesize") or 0) for e in entries)
        duration = sum(float(e.get("duration") or 0) for e in entries)
        values = [(str(len(videos)), L("Vidéos")), (str(len(sounds)), L("Sons")),
                  (size(total), L("Espace utilisé")), (clock(duration), L("Durée totale"))]
        for (value, caption), (v, c) in zip(self.stat_labels, values):
            value.setText(v)
            caption.setText(c)
        self.recent.clear()
        for entry in entries[:30]:
            item = QListWidgetItem(("♪  " if is_audio(entry) else "▶  ") + (entry.get("title") or ""))
            item.setData(Qt.ItemDataRole.UserRole, entry)
            self.recent.addItem(item)

    def _jobs(self, jobs):
        active = [j for j in jobs if j.get("active")]
        self.active_title.setText(L("En cours ({count})", count=len(active)) if active else L("En cours"))
        self.active.clear()
        for job in active[:20]:
            percent = int((job.get("fraction") or 0) * 100)
            self.active.addItem(f"{percent:3d} %   {job.get('title') or job.get('url')}")
        if not active:
            self.active.addItem(L("Aucun téléchargement en cours."))

    def _send(self):
        text = self.link.text().strip()
        if text:
            self.window_.open_download(text, start=True)
            self.link.clear()

    def _play_recent(self, item):
        entry = item.data(Qt.ItemDataRole.UserRole)
        if entry:
            self.window_.play_path(entry.get("filepath"))
