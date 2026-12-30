"""Vidéo ou son ? Le même choix partout : page Télécharger, navigateur et bouton flottant."""

from PySide6.QtCore import QSettings, Qt, Signal
from PySide6.QtWidgets import QCheckBox, QComboBox, QDialog, QHBoxLayout, QLabel, QPushButton, QVBoxLayout, QWidget

from .. import theme
from ..i18n import L

QUALITIES = ("Meilleure", "2160p", "1440p", "1080p", "720p", "480p", "360p")
MUSIC = ("soundcloud.com", "music.youtube.com", "bandcamp.com", "audiomack.com")


def asks():
    return QSettings().value("askFormat", True, type=bool)


class FormatChoice(QWidget):
    """« Vidéo | Son seul », puis la qualité. Le choix est gardé pour la fois suivante."""
    changed = Signal()

    def __init__(self, keep=True):
        super().__init__()
        self.keep = keep
        row = QHBoxLayout(self)
        row.setContentsMargins(0, 0, 0, 0)
        row.setSpacing(8)
        self.buttons = {}
        for media, text in (("video", "▶   " + L("Vidéo")), ("audio", "♪   " + L("Son seul"))):
            button = QPushButton(text)
            button.setCheckable(True)
            button.setMinimumHeight(40)
            button.setMinimumWidth(130)
            button.setStyleSheet(theme.toggle())
            button.setCursor(Qt.CursorShape.PointingHandCursor)
            button.clicked.connect(lambda _c=False, m=media: self.pick(m))
            row.addWidget(button)
            self.buttons[media] = button
        self.quality = QComboBox()
        self.quality.setMinimumHeight(40)
        for value in QUALITIES:
            self.quality.addItem(L("Meilleure qualité") if value == "Meilleure" else value, value)
        self.quality.activated.connect(lambda _i: self._changed())
        row.addWidget(self.quality)
        row.addStretch(1)
        self.reload()

    def reload(self):
        """Reprend les réglages (ils ont pu changer ailleurs)."""
        self.quality.setCurrentIndex(max(0, self.quality.findData(QSettings().value("defaultQuality", "1080p"))))
        self._paint(QSettings().value("defaultMedia", "video"))

    def _paint(self, media):
        self.media = "audio" if media == "audio" else "video"
        for key, button in self.buttons.items():
            button.setChecked(key == self.media)
        self.quality.setVisible(self.media == "video")

    def pick(self, media):
        self._paint(media)
        self._changed()

    def _changed(self):
        if self.keep:
            self.save()
        self.changed.emit()

    def save(self):
        QSettings().setValue("defaultMedia", self.media)
        QSettings().setValue("defaultQuality", self.quality.currentData())

    def value(self):
        """(« video » ou « audio », qualité ou None)"""
        return self.media, self.quality.currentData() if self.media == "video" else None


class FormatDialog(QDialog):
    """La question posée avant un téléchargement lancé du navigateur."""

    def __init__(self, parent, url, title, start):
        super().__init__(parent)
        self.start = start
        self.setWindowTitle(L("Télécharger"))
        self.setMinimumWidth(480)
        box = QVBoxLayout(self)
        box.setContentsMargins(24, 20, 24, 20)
        box.setSpacing(14)
        name = QLabel(title or url)
        name.setTextFormat(Qt.TextFormat.PlainText)
        name.setWordWrap(True)
        name.setStyleSheet("font-size:16px; font-weight:700;")
        box.addWidget(name)
        self.choice = FormatChoice(keep=False)
        if any(site in url.lower() for site in MUSIC):
            self.choice.pick("audio")
        box.addWidget(self.choice)
        self.always = QCheckBox(L("Toujours demander : vidéo ou son ?"))
        self.always.setChecked(True)
        box.addWidget(self.always)
        self.go = QPushButton()
        self.go.setObjectName("primary")
        self.go.setMinimumHeight(44)
        self.go.setDefault(True)
        self.go.clicked.connect(self._go)
        box.addWidget(self.go)
        self.choice.changed.connect(self._paint)
        self._paint()

    def _paint(self):
        self.go.setText(L("Télécharger l'audio") if self.choice.media == "audio" else L("Télécharger la vidéo"))

    def _go(self):
        if not self.always.isChecked():      # ce choix devient celui des prochains téléchargements
            QSettings().setValue("askFormat", False)
            self.choice.save()
        self.accept()
        self.start(*self.choice.value())
