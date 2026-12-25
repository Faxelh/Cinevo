"""Vœux des fêtes : trouvés avec la date du PC, sans réseau, et de retour chaque année.

Une carte sur l'accueil pendant la fête, et les vœux en grand une seule fois
(neige à Noël, confettis au Nouvel An, arrêtés au bout de quelques secondes)."""

import datetime
import math

from PySide6.QtCore import QElapsedTimer, QPointF, QRectF, QSettings, Qt, QTimer
from PySide6.QtGui import QColor, QLinearGradient, QPainter
from PySide6.QtWidgets import QApplication, QFrame, QHBoxLayout, QLabel, QPushButton, QVBoxLayout, QWidget

from . import i18n
from .i18n import L

APP = "Cinevo"


class Season:
    def __init__(self, kind, year):
        self.kind, self.year = kind, year
        self.key = f"{kind}-{year}"
        self.snow = kind == "noel"
        self.colors = ("#0D5C3D", "#B8212E") if self.snow else ("#29216B", "#8C33C7")
        self.symbol = "❄" if self.snow else "✦"

    @property
    def hello(self):
        return {"noel": L("Joyeux Noël"), "reveillon": L("Joyeux réveillon"), "nouvelAn": L("Bonne année")}[self.kind]

    @property
    def title(self):
        return L("Bonne année {year}", year=self.year) if self.kind == "nouvelAn" else self.hello

    @property
    def message(self):
        if self.kind == "noel":
            return L("Que cette fête vous apporte de la joie, de la paix et de beaux moments avec ceux que vous aimez.")
        if self.kind == "reveillon":
            return L("Merci d'avoir passé cette année avec {app}. Profitez de la soirée, et à tout de suite en {year}.",
                     app=APP, year=self.year)
        return L("Santé, joie et réussite, pour vous et pour vos proches. Merci de faire partie de l'aventure {app}.", app=APP)


def season_on(day, russian=False):
    """La fête du jour, s'il y en a une. En russe, Noël est le 7 janvier."""
    if day.month == 12 and day.day == 31:
        return Season("reveillon", day.year + 1)
    if day.month == 1 and day.day <= 5:
        return Season("nouvelAn", day.year)
    if russian:
        return Season("noel", day.year) if day.month == 1 and 6 <= day.day <= 8 else None
    return Season("noel", day.year) if day.month == 12 and 24 <= day.day <= 26 else None


def current():
    if not QSettings().value("seasonWishes", True, type=bool):
        return None
    return season_on(datetime.date.today(), i18n.code() == "ru")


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
    """Carte discrète de l'accueil : la toucher rouvre les vœux, la croix la range jusqu'à la prochaine fête."""

    def __init__(self, open_wishes):
        super().__init__()
        self.open_wishes = open_wishes
        self.box = QVBoxLayout(self)
        self.box.setContentsMargins(0, 0, 0, 0)
        self.card = None
        self.key = None
        self.hide()

    def refresh(self):
        season = current()
        wanted = season is not None and QSettings().value("seasonHidden", "") != season.key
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
        row.addWidget(_label(season.symbol, "font-size:28px;"))
        texts = QVBoxLayout()
        texts.setSpacing(2)
        texts.addWidget(_label(season.title, "font-size:18px; font-weight:700;"))
        texts.addWidget(_label(season.message, "font-size:13px;", wrap=True))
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
        QSettings().setValue("seasonHidden", season.key)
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
        box.addWidget(_label(season.symbol, "font-size:44px;", center=True))
        for text, style in ((season.title, "font-size:27px; font-weight:800;"), (season.message, "font-size:15px;")):
            label = _label(text, style, wrap=True, center=True)
            label.setFixedWidth(340)
            label.ensurePolished()
            label.setMinimumHeight(label.heightForWidth(340) + 4)  # sinon Qt coupe la première et la dernière ligne
            box.addWidget(label, 0, Qt.AlignmentFlag.AlignHCenter)
        box.addWidget(_label(L("Faxel, créateur de {app}", app=APP), "font-size:12px; font-weight:600;", center=True))
        self.button = QPushButton(L("Merci !"))
        self.button.setFixedHeight(44)
        self.button.setCursor(Qt.CursorShape.PointingHandCursor)
        self.button.setStyleSheet(f"QPushButton {{ background:white; color:{season.colors[0]}; border:none; border-radius:22px;"
                                  " font-size:15px; font-weight:700; }")
        self.button.clicked.connect(self.close_wishes)
        box.addWidget(self.button)
        copy = QPushButton(L("Copier mes vœux"))
        copy.setStyleSheet("QPushButton { background:transparent; color:white; border:none; font-weight:600; }")
        copy.setCursor(Qt.CursorShape.PointingHandCursor)
        copy.clicked.connect(lambda: (QApplication.clipboard().setText(season.title + " !\n" + season.message),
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
