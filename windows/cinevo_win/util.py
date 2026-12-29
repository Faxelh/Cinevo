"""Petits outils communs : vignettes, formats, notifications, boutons à icône."""

import unicodedata
import hashlib
import os

from PySide6.QtCore import QObject, QPoint, QRect, QSize, QTimer, QUrl, Qt, Signal
from PySide6.QtGui import QColor, QPainter, QPixmap
from PySide6.QtNetwork import QNetworkAccessManager, QNetworkRequest
from PySide6.QtWidgets import QLabel, QLayout, QToolButton, QWidget

from . import theme

AUDIO_EXT = {".m4a", ".mp3", ".aac", ".wav", ".flac", ".aif", ".aiff", ".caf", ".m4b", ".ogg", ".opus", ".wma"}


def plain(text):
    """Sans accents, majuscules ni apostrophe courbe : « Beyoncé » et « beyonce » se valent."""
    text = unicodedata.normalize("NFD", str(text or "")).replace("’", "'")
    return "".join(c for c in text if not unicodedata.combining(c)).lower()


def found(entry, words):
    """Tous les mots, dans n'importe quel ordre : titre, artiste, album (dossier) ou nom du fichier."""
    text = plain(" ".join(str(entry.get(key) or "") for key in ("title", "uploader", "platform_name", "filepath")))
    return all(word in text for word in words)


def is_audio(entry):
    path = entry.get("filepath") or ""
    return entry.get("media_type") == "audio" or os.path.splitext(path)[1].lower() in AUDIO_EXT


def clock(seconds):
    seconds = int(max(0, seconds or 0))
    h, rest = divmod(seconds, 3600)
    m, s = divmod(rest, 60)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m}:{s:02d}"


def size(value):
    value = float(value or 0)
    for unit in ("o", "Ko", "Mo", "Go"):
        if value < 1024 or unit == "Go":
            return f"{value:.0f} {unit}" if unit in ("o", "Ko") else f"{value:.1f} {unit}".replace(".", ",")
        value /= 1024
    return ""


def glyph_icon(glyph, color=None, size=20):
    """Icône dessinée avec la police d'icônes de Windows (nette à toutes les tailles)."""
    from PySide6.QtGui import QIcon
    pixmap = QPixmap(size * 2, size * 2)
    pixmap.fill(Qt.GlobalColor.transparent)
    painter = QPainter(pixmap)
    painter.setRenderHint(QPainter.RenderHint.TextAntialiasing)
    painter.setPen(QColor(color or theme.colors()["text"]))
    painter.setFont(theme.icon_font(int(size * 1.5)))
    painter.drawText(pixmap.rect(), Qt.AlignmentFlag.AlignCenter, theme.ICON.get(glyph, glyph))
    painter.end()
    pixmap.setDevicePixelRatio(2)
    return QIcon(pixmap)


def icon_button(glyph, tip="", size=18, parent=None):
    button = QToolButton(parent)
    button.setText(theme.ICON.get(glyph, glyph))
    button.setFont(theme.icon_font(size))
    button.setToolTip(tip)
    button.setCursor(Qt.CursorShape.PointingHandCursor)
    button.setAutoRaise(True)
    return button


def placeholder(width, height, audio=False):
    pixmap = QPixmap(width, height)
    c = theme.colors()
    pixmap.fill(Qt.GlobalColor.transparent)
    painter = QPainter(pixmap)
    painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    painter.setPen(Qt.PenStyle.NoPen)
    painter.setBrush(QColor(c["surface2"]))
    painter.drawRoundedRect(0, 0, width, height, 12, 12)
    painter.setPen(QColor(c["muted"]))
    painter.setFont(theme.icon_font(int(min(width, height) * 0.35)))
    painter.drawText(pixmap.rect(), Qt.AlignmentFlag.AlignCenter, theme.ICON["music" if audio else "video"])
    painter.end()
    return pixmap


def rounded(pixmap, width, height, radius=10):
    scaled = pixmap.scaled(width, height, Qt.AspectRatioMode.KeepAspectRatioByExpanding,
                           Qt.TransformationMode.SmoothTransformation)
    out = QPixmap(width, height)
    out.fill(Qt.GlobalColor.transparent)
    painter = QPainter(out)
    painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    from PySide6.QtGui import QPainterPath
    path = QPainterPath()
    path.addRoundedRect(0, 0, width, height, radius, radius)
    painter.setClipPath(path)
    painter.drawPixmap((width - scaled.width()) // 2, (height - scaled.height()) // 2, scaled)
    painter.end()
    return out


class _LocalRelay(QObject):
    ready = Signal(str, str)


class Thumbnails(QObject):
    """Vignettes en ligne, gardées sur le disque : une liste de mille vidéos reste fluide."""
    loaded = Signal(str)

    def __init__(self, folder):
        super().__init__()
        self.folder = folder
        os.makedirs(folder, exist_ok=True)
        self.memory = {}
        self.failures = {}
        self.pending = set()
        self.network = QNetworkAccessManager(self)

    def _file(self, url):
        return os.path.join(self.folder, hashlib.sha1(url.encode("utf-8")).hexdigest() + ".img")

    def get(self, url):
        """Image si elle est prête ; sinon None (le signal « loaded » préviendra)."""
        if not url:
            return None
        if url in self.memory:
            return self.memory[url]
        if os.path.isfile(url):
            pixmap = QPixmap(url)
            self.memory[url] = pixmap if not pixmap.isNull() else None
            return self.memory[url]
        path = self._file(url)
        if os.path.isfile(path):
            pixmap = QPixmap(path)
            if not pixmap.isNull():
                self.memory[url] = pixmap
                return pixmap
        if url.startswith("http") and url not in self.pending and len(self.pending) < 24:
            self.pending.add(url)
            reply = self.network.get(QNetworkRequest(QUrl(url)))
            reply.finished.connect(lambda r=reply, u=url: self._done(r, u))
        return None

    def for_entry(self, entry):
        """Vignette d'un élément : celle du site, sinon une image tirée de la vidéo (FFmpeg, en arrière-plan)."""
        pixmap = self.get(entry.get("thumbnail") or "")
        if pixmap is not None:
            return pixmap
        path = entry.get("filepath") or ""
        if not path or is_audio(entry):
            return None
        if path in self.memory:
            return self.memory[path]
        if path in self.pending:
            return None
        from . import ffmpeg
        if not ffmpeg.available():
            return None
        self.pending.add(path)
        if not hasattr(self, "_pool"):
            from concurrent.futures import ThreadPoolExecutor
            self._pool = ThreadPoolExecutor(max_workers=2)   # deux à la fois : la liste reste fluide
            self._relay = _LocalRelay()
            self._relay.ready.connect(self._local_done)
        folder = os.path.join(self.folder, "local")
        self._pool.submit(lambda: self._relay.ready.emit(path, ffmpeg.thumbnail(path, folder) or ""))
        return None

    def _local_done(self, path, image):
        self.pending.discard(path)
        pixmap = QPixmap(image) if image else QPixmap()
        self.memory[path] = pixmap if not pixmap.isNull() else None
        if self.memory[path] is not None:
            self.loaded.emit(path)

    def _done(self, reply, url):
        self.pending.discard(url)
        data = bytes(reply.readAll())
        reply.deleteLater()
        pixmap = QPixmap()
        if data and pixmap.loadFromData(data):
            try:
                with open(self._file(url), "wb") as handle:
                    handle.write(data)
            except OSError:
                pass
            self.memory[url] = pixmap
            while len(self.memory) > 900:          # les plus anciennes sont relues du disque au besoin
                self.memory.pop(next(iter(self.memory)))
            self.loaded.emit(url)
        else:
            self.failures[url] = self.failures.get(url, 0) + 1
            if self.failures[url] >= 2:
                self.memory[url] = None            # image absente : on ne la redemande plus


class Toast(QLabel):
    """Petit message en bas de la fenêtre, qui disparaît tout seul."""

    def __init__(self, parent: QWidget):
        super().__init__(parent)
        self.setObjectName("toast")
        self.setWordWrap(True)
        self.hide()
        self.timer = QTimer(self)
        self.timer.setSingleShot(True)
        self.timer.timeout.connect(self.hide)

    def show_text(self, text, seconds=3.5):
        self.setText(text)
        self.setMaximumWidth(min(560, self.parent().width() - 40))
        self.adjustSize()
        parent = self.parent()
        self.move((parent.width() - self.width()) // 2, parent.height() - self.height() - 28)
        self.raise_()
        self.show()
        self.timer.start(int(seconds * 1000))


class FlowLayout(QLayout):
    """Boutons côte à côte, qui passent à la ligne quand la place manque."""

    def __init__(self, parent=None, spacing=8):
        super().__init__(parent)
        self._items = []
        self._gap = spacing
        self.setContentsMargins(0, 0, 0, 0)

    def addItem(self, item):
        self._items.append(item)

    def count(self):
        return len(self._items)

    def itemAt(self, index):
        return self._items[index] if 0 <= index < len(self._items) else None

    def takeAt(self, index):
        return self._items.pop(index) if 0 <= index < len(self._items) else None

    def expandingDirections(self):
        return Qt.Orientation(0)

    def hasHeightForWidth(self):
        return True

    def heightForWidth(self, width):
        return self._place(QRect(0, 0, width, 0), apply=False)

    def setGeometry(self, rect):
        super().setGeometry(rect)
        self._place(rect, apply=True)

    def sizeHint(self):
        return self.minimumSize()

    def minimumSize(self):
        size = QSize()
        for item in self._items:
            size = size.expandedTo(item.minimumSize())
        return size

    def _place(self, rect, apply):
        x, y, line = rect.x(), rect.y(), 0
        for item in self._items:
            if item.isEmpty():          # bouton caché : il ne laisse pas de trou
                continue
            hint = item.sizeHint()
            if x > rect.x() and x + hint.width() > rect.right() + 1:
                x, y, line = rect.x(), y + line + self._gap, 0
            if apply:
                item.setGeometry(QRect(QPoint(x, y), hint))
            x += hint.width() + self._gap
            line = max(line, hint.height())
        return y + line - rect.y()
