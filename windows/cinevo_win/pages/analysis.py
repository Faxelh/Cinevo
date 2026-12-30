"""Résultat de l'analyse d'un lien : la vidéo avec ses vraies qualités à toucher, ou la playlist
avec ses éléments à cocher. Rien n'est téléchargé avant que l'on ait choisi."""

from PySide6.QtCore import QSettings, Qt, Signal
from PySide6.QtWidgets import (QFrame, QHBoxLayout, QLabel, QLineEdit, QListWidget, QListWidgetItem, QPushButton,
                               QSizePolicy, QVBoxLayout, QWidget)

from .. import theme
from ..i18n import L
from ..util import FlowLayout, clock, icon_button, placeholder, rounded

BATCH = 500      # le moteur accepte 500 éléments à la fois


def best_match(qualities, wanted):
    """La qualité proposée la plus proche de celle des Réglages, sans la dépasser si possible."""
    if wanted in qualities or not qualities:
        return wanted if qualities else None
    height = lambda q: int(q[:-1]) if q[:-1].isdigit() else 0  # noqa: E731
    numbered = [q for q in qualities if height(q)]
    if not height(wanted) or not numbered:
        return qualities[0]
    below = [q for q in numbered if height(q) <= height(wanted)]
    return max(below, key=height) if below else min(numbered, key=height)


class AnalysisCard(QFrame):
    closed = Signal()
    playlist = Signal(str)       # « voir toute la playlist »

    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.info = None
        self.choice = None
        self.setObjectName("card")
        layout = QVBoxLayout(self)
        layout.setContentsMargins(18, 16, 18, 16)
        layout.setSpacing(12)

        head = QHBoxLayout()
        head.setSpacing(18)
        self.thumb = QLabel()
        self.thumb.setFixedSize(256, 144)
        head.addWidget(self.thumb, 0, Qt.AlignmentFlag.AlignTop)
        text = QVBoxLayout()
        text.setSpacing(6)
        self.title = QLabel()
        self.title.setWordWrap(True)
        self.title.setTextFormat(Qt.TextFormat.PlainText)
        self.title.setStyleSheet("font-size:18px; font-weight:700;")
        self.detail = QLabel()
        self.detail.setObjectName("subtitle")
        self.detail.setTextFormat(Qt.TextFormat.PlainText)
        self.pick_label = QLabel(L("Choisissez la qualité :"))
        self.pick_label.setObjectName("subtitle")
        self.chips = QWidget()
        self.chips_layout = FlowLayout(self.chips, 8)
        text.addWidget(self.title)
        text.addWidget(self.detail)
        text.addSpacing(4)
        text.addWidget(self.pick_label)
        text.addWidget(self.chips)
        text.addStretch(1)
        head.addLayout(text, 1)
        close = icon_button("close", L("Fermer"))
        close.clicked.connect(self.closed)
        head.addWidget(close, 0, Qt.AlignmentFlag.AlignTop)
        layout.addLayout(head)

        # Éléments d'une playlist
        self.items = QWidget()
        items = QVBoxLayout(self.items)
        items.setContentsMargins(0, 0, 0, 0)
        tools = QHBoxLayout()
        self.filter = QLineEdit()
        self.filter.setPlaceholderText(L("Filtrer la liste"))
        self.filter.textChanged.connect(self._filter)
        everything = QPushButton(L("Tout cocher"))
        everything.clicked.connect(lambda: self._check(True))
        nothing = QPushButton(L("Tout décocher"))
        nothing.clicked.connect(lambda: self._check(False))
        tools.addWidget(self.filter, 1)
        tools.addWidget(everything)
        tools.addWidget(nothing)
        items.addLayout(tools)
        self.list = QListWidget()
        self.list.setUniformItemSizes(True)
        self.list.setMinimumHeight(180)
        self.list.itemChanged.connect(lambda _i: self._paint_button())
        items.addWidget(self.list, 1)
        layout.addWidget(self.items, 1)

        foot = QHBoxLayout()
        self.whole = QPushButton(L("Voir toute la playlist"))
        self.whole.clicked.connect(lambda: self.playlist.emit(self.info.get("playlist_url") or ""))
        self.go = QPushButton()
        self.go.setObjectName("primary")
        self.go.setMinimumHeight(40)
        self.go.clicked.connect(self._download)
        foot.addWidget(self.whole)
        foot.addStretch(1)
        foot.addWidget(self.go)
        layout.addLayout(foot)
        window.thumbnails.loaded.connect(self._thumb_loaded)

    # -- contenu ----------------------------------------------------------

    def show_info(self, info):
        self.info = info
        listing = info.get("kind") == "playlist"
        entries = info.get("entries") or []
        self.title.setText(info.get("title") or "")
        parts = [info.get("platform_name") or "", info.get("uploader") or ""]
        if info.get("duration"):
            parts.append(clock(info["duration"]))
        if listing:
            total = sum(float(e.get("duration") or 0) for e in entries)
            parts += [L("{count} éléments", count=len(entries)), clock(total) if total else ""]
        if info.get("photo_count"):
            parts.append(L("{count} photos", count=info["photo_count"]))
        self.detail.setText("  ·  ".join(p for p in parts if p))
        self._paint_thumb()

        if listing:
            qualities = ["Meilleure", "2160p", "1440p", "1080p", "720p", "480p"]
        elif info.get("video_ok", True):
            qualities = info.get("qualities") or ["Meilleure"]
        else:
            qualities = []
        photo = info.get("kind") == "photo"
        audio = info.get("audio_ok", True) and (not photo or info.get("has_music"))
        self._fill_chips([("video", q) for q in qualities] + ([("audio", None)] if audio else []), photo)

        self.list.blockSignals(True)
        self.list.clear()
        for number, entry in enumerate(entries, 1):
            name = f"{number}.  {entry.get('title') or entry['url']}"
            if entry.get("duration"):
                name += f"   ({clock(entry['duration'])})"
            item = QListWidgetItem(name)
            item.setFlags(Qt.ItemFlag.ItemIsEnabled | Qt.ItemFlag.ItemIsUserCheckable)
            item.setCheckState(Qt.CheckState.Checked)
            item.setData(Qt.ItemDataRole.UserRole, entry)
            self.list.addItem(item)
        self.list.blockSignals(False)
        self.filter.clear()
        self.items.setVisible(listing)
        self.thumb.setVisible(not listing)
        self.whole.setVisible(bool(info.get("playlist_url")))
        self.setSizePolicy(QSizePolicy.Policy.Preferred,
                           QSizePolicy.Policy.Expanding if listing else QSizePolicy.Policy.Maximum)
        self._paint_button()

    def _fill_chips(self, choices, photo):
        while self.chips_layout.count():
            self.chips_layout.takeAt(0).widget().deleteLater()
        self.buttons = {}
        for media, quality in choices:
            if media == "audio":
                label = "♪  " + L("Son seul")
            elif photo:
                label = L("Photos")
            else:
                label = L("Meilleure qualité") if quality == "Meilleure" else quality
                height = int(quality[:-1]) if quality[:-1].isdigit() else 0
                label += {2160: "  4K", 4320: "  8K", 1080: "  HD"}.get(height, "")
            button = QPushButton(label)
            button.setObjectName("chip")
            button.setCheckable(True)
            button.setCursor(Qt.CursorShape.PointingHandCursor)
            button.clicked.connect(lambda _c=False, c=(media, quality): self._choose(c))
            self.chips_layout.addWidget(button)
            self.buttons[(media, quality)] = button
        videos = [q for m, q in choices if m == "video"]
        settings = QSettings()
        if settings.value("defaultMedia", "video") == "audio" and ("audio", None) in self.buttons or not videos:
            first = ("audio", None) if ("audio", None) in self.buttons else None
        else:
            first = ("video", best_match(videos, settings.value("defaultQuality", "1080p")))
        self._choose(first)

    def _choose(self, choice):
        self.choice = choice
        for key, button in self.buttons.items():
            button.setChecked(key == choice)
        self._paint_button()

    def prefer(self, media, quality):
        """Le choix fait au-dessus de la carte s'applique au lien déjà analysé."""
        if not self.info or self.isHidden():
            return
        if media == "audio":
            wanted = ("audio", None)
        else:
            videos = [q for m, q in self.buttons if m == "video"]
            wanted = ("video", best_match(videos, quality)) if videos else None
        if wanted in self.buttons:
            self._choose(wanted)

    def _thumb_loaded(self, url):
        if self.info and url == self.info.get("thumbnail"):
            self._paint_thumb()

    def _paint_thumb(self):
        pixmap = self.window_.thumbnails.get(self.info.get("thumbnail") or "")
        self.thumb.setPixmap(rounded(pixmap, 256, 144, 12) if pixmap else placeholder(256, 144))

    # -- playlist ---------------------------------------------------------

    def checked(self):
        items = (self.list.item(i) for i in range(self.list.count()))
        return [i.data(Qt.ItemDataRole.UserRole) for i in items if i.checkState() == Qt.CheckState.Checked]

    def _check(self, on):
        """Coche ou décoche les éléments visibles (le filtre permet de prendre seulement une saison, un artiste…)."""
        self.list.blockSignals(True)
        for i in range(self.list.count()):
            if not self.list.item(i).isHidden():
                self.list.item(i).setCheckState(Qt.CheckState.Checked if on else Qt.CheckState.Unchecked)
        self.list.blockSignals(False)
        self._paint_button()

    def _filter(self, text):
        wanted = text.lower().strip()
        for i in range(self.list.count()):
            name = self.list.item(i).text().lower()
            self.list.item(i).setHidden(wanted not in name)

    def _paint_button(self):
        if self.info and self.info.get("kind") == "playlist":
            count = len(self.checked())
            self.go.setText(L("Télécharger la sélection ({count})", count=count))
            self.go.setEnabled(count > 0 and self.choice is not None)
        else:
            self.go.setText(L("Télécharger"))
            self.go.setEnabled(self.choice is not None)

    # -- téléchargement ---------------------------------------------------

    def _download(self):
        if not self.info or not self.choice:
            return
        media, quality = self.choice
        if self.info.get("kind") == "playlist":
            items = [{"url": e["url"], "title": e.get("title"), "media_type": media, "quality": quality}
                     for e in self.checked()]
        else:
            items = [{"url": self.info["url"], "title": self.info.get("title"), "media_type": media, "quality": quality}]
        for start in range(0, len(items), BATCH):
            self.window_.engine.call_async("import", None, items=items[start:start + BATCH], media_type=media, quality=quality)
        self.window_.toast(L("Ajouté à la file d'attente."))
        self.closed.emit()
