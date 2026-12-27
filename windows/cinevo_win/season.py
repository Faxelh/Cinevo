"""Vœux des fêtes : trouvés avec la date du PC, sans réseau, et de retour chaque année.

Une carte sur l'accueil pendant la fête, et les vœux en grand au premier passage
(neige à Noël, confettis au Nouvel An, arrêtés au bout de quelques secondes).
Le message est assemblé tout seul à partir du livre de vœux, un nouveau toutes les 5 minutes."""

import datetime
import json
import math
import os
import sys
import time

from PySide6.QtCore import QElapsedTimer, QPointF, QRect, QRectF, QSettings, QStandardPaths, Qt, QTimer
from PySide6.QtGui import QColor, QFont, QFontMetrics, QImage, QLinearGradient, QPainter, QPen, QPixmap
from PySide6.QtWidgets import QApplication, QFileDialog, QFrame, QHBoxLayout, QLabel, QLineEdit, QPushButton, QVBoxLayout, QWidget

from . import i18n
from .i18n import L

APP = "Cinevo"
PERIOD = 300
_book = {}
_turned = 0


def slot():
    return int(time.time() // PERIOD) + _turned


def another():
    """« Un autre message »."""
    global _turned
    _turned += 1


def _load_book():
    """voeux.json, le même que sur iPhone et Android ; lu une seule fois, pendant les fêtes."""
    if not _book:
        base = getattr(sys, "_MEIPASS", "")
        here = os.path.dirname(os.path.abspath(__file__))
        for path in (os.path.join(base, "voeux.json"), os.path.join(here, "..", "..", "ios", "Resources", "voeux.json")):
            if os.path.isfile(path):
                with open(path, encoding="utf-8") as file:
                    _book.update(json.load(file))
                break
    return _book.get(i18n.code()) or _book.get("en")


class Season:
    def __init__(self, kind, year):
        self.kind, self.year = kind, year
        self.key = f"{kind}-{year}"
        self.today = f"{self.key}-{datetime.date.today().isoformat()}"     # ce que la croix range
        self.snow = kind in ("noel", "fetes")
        self.colors = ("#0D5C3D", "#B8212E") if self.snow else ("#29216B", "#8C33C7")
        self.symbol = "❄" if self.snow else "✦"

    @property
    def hello(self):
        return {"noel": L("Joyeux Noël"), "fetes": L("Joyeuses fêtes"), "reveillon": L("Joyeux réveillon"), "nouvelAn": L("Bonne année")}[self.kind]

    @property
    def title(self):
        return L("Bonne année {year}", year=self.year) if self.kind == "nouvelAn" else self.hello

    @property
    def title_with_name(self):
        name = str(QSettings().value("profile/name", "") or "").strip()
        return f"{self.title}, {name}" if name else self.title

    def message(self, number=None):
        """Une accroche, un souhait et une fin : 2 200 messages différents avant qu'un seul ne revienne."""
        number = slot() if number is None else number
        book = _load_book()
        if not book:
            return L("Santé, joie et réussite, pour vous et pour vos proches. Merci de faire partie de l'aventure {app}.", app=APP)
        first, middle, last = book["debut"][self.kind], book["propre"][self.kind] + book["souhait"], book["fin"]
        text = " ".join((first[number % len(first)], middle[number % len(middle)], last[number % len(last)]))
        return text.replace("{year}", str(self.year)).replace("{app}", APP)


def season_on(day, russian=False):
    """La fête du jour, s'il y en a une. En russe, Noël est le 7 janvier."""
    if day.month == 12 and day.day == 31:
        return Season("reveillon", day.year + 1)
    if day.month == 1 and day.day <= 10:
        return Season("noel" if russian and 6 <= day.day <= 8 else "nouvelAn", day.year)
    if day.month != 12 or day.day < 24:
        return None
    # Du 27 au 30 : les fêtes continuent, on souhaite déjà l'année suivante.
    return Season("noel", day.year) if not russian and day.day <= 26 else Season("fetes", day.year + 1)


def current():
    if not QSettings().value("seasonWishes", True, type=bool):
        return None
    return season_on(datetime.date.today(), i18n.code() == "ru")


def picture(season, message):
    """La carte de vœux en image (1200 px de large), sans les boutons."""
    from .app import resource
    width, margin, side, gap = 1200, 90, 720, 44
    room, flags = width - 2 * margin, int(Qt.AlignmentFlag.AlignHCenter | Qt.TextFlag.TextWordWrap)
    parts, height = [], margin * 2 + side
    for text, points, weight, shade in ((season.title_with_name, 92, 800, 255), (message, 52, 400, 255),
                                        (L("{app} vous souhaite le meilleur", app=APP), 40, 600, 215)):
        font = QFont(QApplication.font())
        font.setPixelSize(points)
        font.setWeight(QFont.Weight(weight))
        tall = QFontMetrics(font).boundingRect(QRect(0, 0, room, 9999), flags, text).height()
        parts.append((text, font, shade, tall))
        height += tall + gap
    image = QImage(width, height, QImage.Format.Format_RGB32)
    painter = QPainter(image)
    painter.setRenderHints(QPainter.RenderHint.Antialiasing | QPainter.RenderHint.SmoothPixmapTransform)
    fill = QLinearGradient(0, 0, width, height)
    fill.setColorAt(0, QColor(season.colors[0]))
    fill.setColorAt(1, QColor(season.colors[1]))
    painter.fillRect(image.rect(), fill)
    code = i18n.code() if i18n.code() in ("fr", "en", "es", "de", "ru") else "en"
    seal = QImage(resource("fetes", f"fete_{'an' if season.kind == 'nouvelAn' else season.kind}_{code}.png"))
    if not seal.isNull():
        painter.drawImage(QRect((width - side) // 2, margin, side, side), seal)
    top = margin + side + gap
    for text, font, shade, tall in parts:
        painter.setFont(font)
        painter.setPen(QColor(255, 255, 255, shade))
        painter.drawText(QRect(margin, top, room, tall + 8), flags, text)
        top += tall + gap
    painter.end()
    return image


def emblem(season, side):
    """Le médaillon de la fête, dans la langue de l'app ; None s'il manque."""
    from .app import resource
    kind = "an" if season.kind == "nouvelAn" else season.kind
    code = i18n.code() if i18n.code() in ("fr", "en", "es", "de", "ru") else "en"
    picture = QPixmap(resource("fetes", f"fete_{kind}_{code}.png"))
    if picture.isNull():
        return None
    ratio = QApplication.primaryScreen().devicePixelRatio() if QApplication.primaryScreen() else 1
    picture = picture.scaled(int(side * ratio), int(side * ratio), Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation)
    picture.setDevicePixelRatio(ratio)
    label = QLabel()
    label.setPixmap(picture)
    label.setFixedSize(side, side)
    label.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
    label.setAccessibleName(season.title)
    return label


class Snowfall(QWidget):
    """Flocons (ou confettis) qui descendent doucement sur l'accueil, sans gêner les clics. Rien ne tourne quand la page est cachée."""

    def __init__(self, parent, season):
        super().__init__(parent)
        self.season = season
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self.flakes = [tuple((i + 1) * step % 1 for step in (0.618034, 0.414214, 0.732051, 0.236068, 0.302776, 0.541381)) for i in range(26)]
        self.clock = QElapsedTimer()
        self.clock.start()
        self.timer = QTimer(self)
        self.timer.setInterval(50)
        self.timer.timeout.connect(self.update)
        parent.installEventFilter(self)
        self.setGeometry(parent.rect())

    def eventFilter(self, _watched, event):
        if event.type() == event.Type.Resize:
            self.setGeometry(self.parentWidget().rect())
        return False

    def showEvent(self, event):
        super().showEvent(event)
        self.timer.start()

    def hideEvent(self, event):
        super().hideEvent(event)
        self.timer.stop()

    def paintEvent(self, _event):
        from . import theme
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        now, dark = self.clock.elapsed() / 1000, theme.is_dark()
        for x, y, size, speed, phase, hue in self.flakes:
            fall = (y + now * (0.018 + speed * 0.03)) % 1.1 - 0.05
            side = 5 + size * 8
            painter.save()
            painter.translate((x + math.sin(now * 0.5 + phase * 6.28) * 0.02) * self.width(), fall * self.height())
            painter.rotate((now * 0.35 + phase * 6.28) * 57.3)
            if self.season.snow:
                pen = QPen(QColor(255, 255, 255, 105) if dark else QColor(120, 150, 200, 100), 1.4)
                painter.setPen(pen)
                for _ in range(3):
                    painter.drawLine(QPointF(-side / 2, 0), QPointF(side / 2, 0))
                    for end in (-1, 1):
                        tip = end * side * .3
                        painter.drawLine(QPointF(tip, 0), QPointF(tip + end * side * .13, side * .13))
                        painter.drawLine(QPointF(tip, 0), QPointF(tip + end * side * .13, -side * .13))
                    painter.rotate(60)
            else:
                painter.setPen(Qt.PenStyle.NoPen)
                painter.setBrush(QColor.fromHsvF(hue, 0.6, 1, 0.55))
                painter.drawRoundedRect(QRectF(-side * .4, -side * .18, side * .8, side * .36), 1.5, 1.5)
            painter.restore()
        painter.end()


def _gradient(widget, colors):
    shade = QLinearGradient(0, 0, widget.width(), widget.height())
    shade.setColorAt(0, QColor(colors[0]))
    shade.setColorAt(1, QColor(colors[1]))
    return shade


def _label(text, style, wrap=False, center=False):
    label = QLabel(text)
    label.setTextFormat(Qt.TextFormat.PlainText)
    label.setStyleSheet("background:transparent; color:white; " + style)
    label.setWordWrap(wrap)
    if center:
        label.setAlignment(Qt.AlignmentFlag.AlignCenter)
    return label


class _Card(QFrame):
    """Fond en dégradé aux coins ronds."""

    def __init__(self, season, radius):
        super().__init__()
        self.season, self.radius = season, radius

    def paintEvent(self, _event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setPen(Qt.PenStyle.NoPen)
        painter.setBrush(_gradient(self, self.season.colors))
        painter.drawRoundedRect(self.rect(), self.radius, self.radius)


class SeasonBanner(QWidget):
    """Carte discrète de l'accueil : la toucher rouvre les vœux, la croix la range jusqu'à demain."""

    def __init__(self, open_wishes):
        super().__init__()
        self.open_wishes = open_wishes
        self.box = QVBoxLayout(self)
        self.box.setContentsMargins(0, 0, 0, 0)
        self.card = None
        self.key = None
        self.text = None
        # Un nouveau message toutes les 5 minutes, seulement quand la carte est à l'écran.
        self.turn = QTimer(self)
        self.turn.setSingleShot(True)
        self.turn.timeout.connect(self._turn)
        self.hide()

    def showEvent(self, event):
        super().showEvent(event)
        self._turn()

    def hideEvent(self, event):
        super().hideEvent(event)
        self.turn.stop()

    def _turn(self):
        season = current()
        if season is None or self.key != season.key:
            if self.key is not None:
                self.refresh()
        elif self.text:
            self.text.setText(season.message())
        if self.isVisible():
            self.turn.start(int((PERIOD - time.time() % PERIOD) * 1000) + 300)

    def refresh(self):
        season = current()
        wanted = season is not None and QSettings().value("seasonHidden", "") != season.today
        self.setVisible(wanted)
        if not wanted or self.key == season.key:
            return
        if self.card:
            self.card.deleteLater()
        self.key = season.key
        self.card = card = _Card(season, 18)
        card.setCursor(Qt.CursorShape.PointingHandCursor)
        card.mouseReleaseEvent = lambda _event: self.open_wishes(season)
        row = QHBoxLayout(card)
        row.setContentsMargins(20, 14, 12, 14)
        row.setSpacing(16)
        row.addWidget(emblem(season, 118) or _label(season.symbol, "font-size:28px;"))
        texts = QVBoxLayout()
        texts.setSpacing(2)
        texts.addWidget(_label(season.title_with_name, "font-size:18px; font-weight:700;"))
        self.text = _label(season.message(), "font-size:13px;", wrap=True)
        texts.addWidget(self.text)
        row.addLayout(texts, 1)
        close = QPushButton("✕")
        close.setFixedSize(34, 34)
        close.setToolTip(L("Fermer"))
        close.setStyleSheet("QPushButton { background:rgba(255,255,255,40); color:white; border:none; border-radius:17px; padding:0; }"
                            "QPushButton:hover { background:rgba(255,255,255,80); }")
        close.clicked.connect(lambda: self._dismiss(season))
        row.addWidget(close, 0, Qt.AlignmentFlag.AlignTop)
        self.box.addWidget(card)

    def _dismiss(self, season):
        QSettings().setValue("seasonHidden", season.today)
        self.hide()


class SeasonWishes(QWidget):
    """Les vœux en grand, posés sur la fenêtre."""

    def __init__(self, parent, season):
        super().__init__(parent)
        self.season = season
        self.flakes = [tuple((i + 1) * step % 1 for step in (0.618034, 0.414214, 0.732051, 0.236068, 0.302776, 0.541381))
                       for i in range(56)]
        self.clock = QElapsedTimer()
        self.clock.start()
        self.time = 0.0
        self.card = card = _Card(season, 26)
        card.setParent(self)
        card.setFixedWidth(400)
        box = QVBoxLayout(card)
        box.setContentsMargins(30, 26, 30, 24)
        box.setSpacing(12)
        box.addWidget(emblem(season, 200) or _label(season.symbol, "font-size:44px;", center=True), 0, Qt.AlignmentFlag.AlignHCenter)
        self.words = _label(season.message(), "font-size:15px;", wrap=True, center=True)
        self.heading = _label(season.title_with_name, "font-size:27px; font-weight:800;", wrap=True, center=True)
        for label in (self.heading, self.words):
            label.setFixedWidth(340)
            box.addWidget(label, 0, Qt.AlignmentFlag.AlignHCenter)
            self._height(label)
        # Pas encore de nom : on le demande ici, une fois, pour des vœux à son nom.
        self.who = QLineEdit()
        self.who.setPlaceholderText(L("Votre prénom"))
        self.who.setMaxLength(32)
        self.who.setFixedSize(240, 38)
        self.who.setStyleSheet("QLineEdit { background:rgba(255,255,255,46); color:white; border:none; border-radius:19px; padding:0 16px; font-size:14px; }")
        self.who.returnPressed.connect(self._keep_name)
        self.who.setVisible(season.title == season.title_with_name)
        box.insertWidget(2, self.who, 0, Qt.AlignmentFlag.AlignHCenter)
        self.other = QPushButton("⟳  " + L("Un autre message"))
        self.other.setCursor(Qt.CursorShape.PointingHandCursor)
        self.other.setFixedHeight(34)
        self.other.setStyleSheet("QPushButton { background:rgba(255,255,255,46); color:white; border:none; border-radius:17px;"
                                 " padding:0 16px; font-size:13px; font-weight:600; }"
                                 "QPushButton:hover { background:rgba(255,255,255,80); }")
        self.other.clicked.connect(self._another)
        box.addWidget(self.other, 0, Qt.AlignmentFlag.AlignHCenter)
        box.addWidget(_label(L("{app} vous souhaite le meilleur", app=APP), "font-size:12px; font-weight:600;", center=True))
        self.button = QPushButton(L("Merci !"))
        self.button.setFixedHeight(44)
        self.button.setCursor(Qt.CursorShape.PointingHandCursor)
        self.button.setStyleSheet(f"QPushButton {{ background:white; color:{season.colors[0]}; border:none; border-radius:22px;"
                                  " font-size:15px; font-weight:700; }")
        self.button.clicked.connect(self.close_wishes)
        box.addWidget(self.button)
        save = QPushButton(L("Enregistrer en image"))
        save.setStyleSheet("QPushButton { background:transparent; color:white; border:none; font-weight:600; }")
        save.setCursor(Qt.CursorShape.PointingHandCursor)
        save.clicked.connect(lambda: self._save(save))
        box.addWidget(save)
        copy = QPushButton(L("Copier mes vœux"))
        copy.setStyleSheet("QPushButton { background:transparent; color:white; border:none; font-weight:600; }")
        copy.setCursor(Qt.CursorShape.PointingHandCursor)
        copy.clicked.connect(lambda: (QApplication.clipboard().setText(season.title + " !\n" + self.words.text()),
                                      copy.setText(L("Copié"))))
        box.addWidget(copy)
        parent.installEventFilter(self)
        self._fit()
        self.show()
        self.raise_()
        self.button.setFocus()
        self.timer = QTimer(self)
        self.timer.setInterval(33)
        self.timer.timeout.connect(self._tick)
        self.timer.start()

    @staticmethod
    def _height(label):
        label.ensurePolished()
        label.setMinimumHeight(label.heightForWidth(340) + 4)  # sinon Qt coupe la première et la dernière ligne

    def _save(self, button):
        folder = QStandardPaths.writableLocation(QStandardPaths.StandardLocation.PicturesLocation) or os.path.expanduser("~")
        name = f"Voeux Cinevo {self.season.year}.png"
        path, _kind = QFileDialog.getSaveFileName(self, L("Enregistrer en image"), os.path.join(folder, name), "PNG (*.png)")
        if not path:
            return
        path += "" if path.lower().endswith(".png") else ".png"
        ok = picture(self.season, self.words.text()).save(path, "PNG")
        button.setText(L("Image enregistrée.") if ok else L("L'image n'a pas pu être enregistrée."))
        QTimer.singleShot(4000, button, lambda: button.setText(L("Enregistrer en image")))

    def _keep_name(self):
        name = self.who.text().strip()
        if not name:
            return
        QSettings().setValue("profile/name", name)
        self.who.hide()
        self.heading.setText(self.season.title_with_name)
        self.heading.setMinimumHeight(0)
        self._height(self.heading)
        self._fit()

    def _another(self):
        another()
        self.words.setText(self.season.message())
        self.words.setMinimumHeight(0)
        self._height(self.words)
        self._fit()

    def _tick(self):
        self.time = self.clock.elapsed() / 1000
        if self.time > 14:
            self.timer.stop()
        if self.isVisible():
            self.update()

    def _fit(self):
        self.setGeometry(self.parentWidget().rect())
        self.card.adjustSize()
        self.card.move((self.width() - self.card.width()) // 2, max(0, (self.height() - self.card.height()) // 2))

    def eventFilter(self, _watched, event):
        if event.type() == event.Type.Resize:
            self._fit()
        return False

    def paintEvent(self, _event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.fillRect(self.rect(), QColor(0, 0, 0, 150))
        painter.setPen(Qt.PenStyle.NoPen)
        for x, y, size, speed, phase, hue in self.flakes:
            fall = (y + self.time * (0.05 + speed * 0.09)) % 1.1 - 0.05
            center = QPointF((x + math.sin(self.time * 0.9 + phase * 6.28) * 0.025) * self.width(), fall * self.height())
            side = 4 + size * 6
            if self.season.snow:
                painter.setBrush(QColor(255, 255, 255, int(115 + hue * 115)))
                painter.drawEllipse(center, side / 2, side / 2)
            else:
                painter.save()
                painter.translate(center)
                painter.rotate((self.time * 2 + phase * 6.28) * 57.3)
                painter.setBrush(QColor.fromHsvF(hue, 0.8, 1))
                painter.drawRect(QRectF(-side * 0.65, -side * 0.3, side * 1.3, side * 0.6))
                painter.restore()

    def mousePressEvent(self, event):
        if not self.card.geometry().contains(event.position().toPoint()):
            self.close_wishes()

    def keyPressEvent(self, event):
        if event.key() == Qt.Key.Key_Escape:
            self.close_wishes()

    def close_wishes(self):
        self.timer.stop()
        self.parentWidget().removeEventFilter(self)
        self.hide()
        self.deleteLater()


def turned_on(window):
    """Vœux rallumés dans les Réglages : la carte revient, et un message s'affiche tout de suite."""
    QSettings().remove("seasonHidden")
    season = current()
    if season:
        SeasonWishes(window.centralWidget(), season)


def offer(window):
    """Au premier passage pendant la fête : les vœux s'affichent, une seule fois."""
    season = current()
    if not season or QSettings().value("seasonSeen", "") == season.key:
        return
    if QApplication.activeModalWidget() or not window.isVisible() or window.stack.currentWidget() is window.video:
        QTimer.singleShot(5000, lambda: offer(window))
        return
    QSettings().setValue("seasonSeen", season.key)
    SeasonWishes(window.centralWidget(), season)
