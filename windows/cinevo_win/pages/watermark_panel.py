"""« Retirer un filigrane » : Cinevo cherche le logo dès que la vidéo est choisie, l'apprend et montre l'image avant et après.
On peut toucher le logo, tracer une zone, la déplacer ou l'étirer par ses coins."""

from PySide6.QtCore import QPointF, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QImage, QPainter, QPainterPath, QPen
from PySide6.QtWidgets import QComboBox, QHBoxLayout, QLabel, QPushButton, QSizePolicy, QSlider, QVBoxLayout, QWidget

from .. import theme, wmjob
from ..i18n import L
from ..util import clock

MOST = 8


class _Picture(QWidget):
    """Image de la vidéo et ses zones, en proportions (gauche, haut, droite, bas)."""
    changed = Signal()

    def __init__(self):
        super().__init__()
        self.setMinimumSize(420, 260)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Expanding)
        self.setMouseTracking(True)
        self.image, self.boxes, self.chosen, self.message = None, [], None, ""
        self._drag, self.locked = None, True

    def frame(self):
        if self.image is None:
            return QRectF(self.rect())
        area = self.image.size().scaled(self.size(), Qt.AspectRatioMode.KeepAspectRatio)
        return QRectF((self.width() - area.width()) / 2, (self.height() - area.height()) / 2, area.width(), area.height())

    def _place(self, box):
        f = self.frame()
        return QRectF(QPointF(f.x() + box[0] * f.width(), f.y() + box[1] * f.height()), QPointF(f.x() + box[2] * f.width(), f.y() + box[3] * f.height()))

    def _at(self, point):
        f = self.frame()
        return (min(1, max(0, (point.x() - f.x()) / max(1, f.width()))), min(1, max(0, (point.y() - f.y()) / max(1, f.height()))))

    def _corner(self, point):
        if self.chosen is None or self.chosen >= len(self.boxes):
            return None
        r = self._place(self.boxes[self.chosen])
        for k, corner in enumerate((r.topLeft(), r.topRight(), r.bottomLeft(), r.bottomRight())):
            if (corner - point).manhattanLength() < 16:
                return k
        return None

    def _hit(self, x, y):
        for k in range(len(self.boxes) - 1, -1, -1):
            b = self.boxes[k]
            if b[0] <= x <= b[2] and b[1] <= y <= b[3]:
                return k
        return None

    def mousePressEvent(self, event):
        if self.image is None or self.locked or event.button() != Qt.MouseButton.LeftButton:
            return
        point = event.position()
        x, y = self._at(point)
        corner = self._corner(point)
        if corner is not None:
            b = self.boxes[self.chosen]
            self._drag = ("corner", (b[2] if corner in (0, 2) else b[0], b[3] if corner in (0, 1) else b[1]))
        else:
            hit = self._hit(x, y)
            if hit is not None:
                self.chosen, self._drag = hit, ("move", (x, y, self.boxes[hit]))
            else:
                self._drag = ("new", (x, y))
        self.update()

    def mouseMoveEvent(self, event):
        x, y = self._at(event.position())
        if self._drag is None:
            over = self._corner(event.position()) is not None
            self.setCursor(Qt.CursorShape.SizeAllCursor if over or self._hit(x, y) is not None else Qt.CursorShape.CrossCursor)
            return
        kind, data = self._drag
        if kind == "move":
            b = data[2]
            left = min(max(0, b[0] + x - data[0]), 1 - (b[2] - b[0]))
            top = min(max(0, b[1] + y - data[1]), 1 - (b[3] - b[1]))
            self.boxes[self.chosen] = (left, top, left + b[2] - b[0], top + b[3] - b[1])
        else:
            box = (min(x, data[0]), min(y, data[1]), max(x, data[0]), max(y, data[1]))
            if box[2] - box[0] < .015 or box[3] - box[1] < .012:
                return
            if kind == "new":
                if len(self.boxes) >= MOST:
                    self._drag = None
                    return
                self.boxes.append(box)
                self.chosen, self._drag = len(self.boxes) - 1, ("corner", data)
            else:
                self.boxes[self.chosen] = box
        self.update()

    def mouseReleaseEvent(self, event):
        drag, self._drag = self._drag, None
        if drag is None:
            return
        if drag[0] == "new":                      # un simple clic : une zone autour du logo touché
            if self.chosen is not None:
                self.chosen = None
                self.update()
                return
            if len(self.boxes) >= MOST:
                return
            x, y = self._at(event.position())
            w, h = (.44, .11) if self.image.height() > self.image.width() else (.26, .16)
            left, top = min(max(0, x - w / 2), 1 - w), min(max(0, y - h / 2), 1 - h)
            self.boxes.append((left, top, left + w, top + h))
            self.chosen = len(self.boxes) - 1
        elif drag[0] == "move" and self.boxes[self.chosen] == drag[1][2]:
            self.update()
            return
        self.update()
        self.changed.emit()

    def remove(self):
        if self.chosen is not None and self.chosen < len(self.boxes):
            self.boxes.pop(self.chosen)
            self.chosen = None
            self.update()
            self.changed.emit()

    def paintEvent(self, _event):
        painter = QPainter(self)
        painter.setRenderHints(QPainter.RenderHint.Antialiasing | QPainter.RenderHint.SmoothPixmapTransform)
        frame = self.frame()
        path = QPainterPath()
        path.addRoundedRect(frame, 12, 12)
        painter.fillPath(path, QColor("#000"))
        if self.image is not None:
            painter.save()
            painter.setClipPath(path)
            painter.drawImage(frame, self.image)
            painter.restore()
        for k, box in enumerate(self.boxes):
            r, chosen = self._place(box), k == self.chosen
            pen = QPen(QColor(theme.accent()) if chosen else QColor(255, 255, 255, 190), 2 if chosen else 1.2)
            if not chosen:
                pen.setStyle(Qt.PenStyle.DashLine)
            painter.setPen(pen)
            painter.setBrush(Qt.BrushStyle.NoBrush)
            painter.drawRoundedRect(r, 4, 4)
            if chosen:
                painter.setBrush(QColor("white"))
                for corner in (r.topLeft(), r.topRight(), r.bottomLeft(), r.bottomRight()):
                    painter.drawEllipse(corner, 6, 6)
        if self.message:
            painter.setFont(self.font())
            width = painter.fontMetrics().horizontalAdvance(self.message) + 36
            bubble = QRectF(frame.center().x() - width / 2, frame.center().y() - 19, width, 38)
            painter.setPen(Qt.PenStyle.NoPen)
            painter.setBrush(QColor(0, 0, 0, 185))
            painter.drawRoundedRect(bubble, 19, 19)
            painter.setPen(QColor("white"))
            painter.drawText(bubble, Qt.AlignmentFlag.AlignCenter, self.message)


class WatermarkPanel(QWidget):
    """Émet `ready(bool)` quand la copie peut être lancée."""
    ready = Signal(bool)

    def __init__(self):
        super().__init__()
        self.studio = wmjob.Studio()
        self.studio.searched.connect(self._searched)
        self.studio.learned.connect(self._learned)
        self.studio.shown.connect(self._shown)
        self.path, self.info, self.zones, self.images = None, {}, [], (None, None)
        self.idle = False                 # plus rien ne cherche : à la personne de montrer le logo
        self.later = QTimer(self, singleShot=True, interval=350)
        self.later.timeout.connect(self._learn)
        self.moving = QTimer(self, singleShot=True, interval=180)
        self.moving.timeout.connect(lambda: self.studio.show(self.at()))

        layout = QHBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(18)
        left = QVBoxLayout()
        self.picture = _Picture()
        self.picture.changed.connect(self._edited)
        left.addWidget(self.picture, 1)
        self.time = QSlider(Qt.Orientation.Horizontal)
        self.time.setRange(0, 1000)
        self.time.valueChanged.connect(self._moved)
        self.clock = QLabel("0:00")
        self.clock.setObjectName("subtitle")
        line = QHBoxLayout()
        line.addWidget(self.time, 1)
        line.addWidget(self.clock)
        left.addLayout(line)
        layout.addLayout(left, 3)

        side = QVBoxLayout()
        side.setSpacing(10)
        self.title = QLabel(L("Choisissez une vidéo"))
        self.title.setObjectName("section")
        self.title.setWordWrap(True)
        self.detail = QLabel(L("Cinevo cherche le logo tout seul, dès que la vidéo est choisie."))
        self.detail.setObjectName("subtitle")
        self.detail.setWordWrap(True)
        side.addWidget(self.title)
        side.addWidget(self.detail)
        views = QHBoxLayout()
        self.before, self.after = QPushButton(L("Avant")), QPushButton(L("Après"))
        for button, value in ((self.before, True), (self.after, False)):
            button.setCheckable(True)
            button.setStyleSheet(theme.toggle())
            button.clicked.connect(lambda _c=False, v=value: self._view(v))
            views.addWidget(button)
        side.addLayout(views)
        self.mode = QComboBox()
        for name, key in ((L("Effacer"), "erase"), (L("Flou"), "blur"), (L("Pixels"), "pixelate")):
            self.mode.addItem(name, key)
        self.mode.currentIndexChanged.connect(self._mode_changed)
        side.addWidget(self.mode)
        self.strength = QSlider(Qt.Orientation.Horizontal)
        self.strength.setRange(0, 100)
        self.strength.setValue(50)
        self.strength.setToolTip(L("Intensité"))
        self.strength.valueChanged.connect(lambda _v: self.later.start())
        self.strength.hide()
        side.addWidget(self.strength)
        self.remove = QPushButton(L("Retirer cette zone"))
        self.remove.clicked.connect(self.picture.remove)
        self.clear = QPushButton(L("Tout effacer"))
        self.clear.clicked.connect(self._clear)
        self.again = QPushButton(L("Chercher à nouveau"))
        self.again.clicked.connect(self._search)
        for button in (self.remove, self.clear, self.again):
            side.addWidget(button)
        side.addStretch(1)
        layout.addLayout(side, 2)
        self._view(False)
        self._controls(False)

    # -- déroulement

    def at(self):
        return self.time.value() / 1000 * max(0, (self.info.get("duration") or 0) - .2)

    def open(self, path, info, thumb=None):
        self.path, self.info = path, info
        self.picture.image, self.picture.boxes, self.picture.chosen, self.zones, self.images = QImage(thumb) if thumb else None, [], None, [], (None, None)
        self.studio.stop()
        self.idle = False
        self.ready.emit(False)
        if not info.get("width"):
            self._say(L("Cette vidéo ne peut pas être lue."), "")
            self._controls(False)
            return
        self._say(L("Cinevo cherche tout seul"), L("Il regarde ce qui ne bouge pas pendant que l'image change."), L("Recherche du filigrane…"))
        self._controls(False)
        self.studio.open(path, info)

    def close_video(self):
        self.later.stop()
        self.studio.stop()

    def _search(self):
        self.zones, self.idle = [], False
        self.ready.emit(False)
        self._controls(False)
        self._say(L("Cinevo cherche tout seul"), L("Il regarde ce qui ne bouge pas pendant que l'image change."), L("Recherche du filigrane…"))
        self.studio.search()

    def _searched(self, found):
        if found is None:
            self._say(L("La recherche n'a pas abouti"), L("Cliquez sur « Chercher à nouveau », ou choisissez une autre vidéo."))
            self.again.setEnabled(True)
            return
        self._controls(True)
        if found:
            self.picture.boxes, self.picture.chosen = [tuple(z["box"]) for z in found], None
            moment = self.studio.moment(found[0]["on"])
            self.time.blockSignals(True)
            self.time.setValue(round(moment / max(.1, (self.info.get("duration") or 1) - .2) * 1000))
            self.time.blockSignals(False)
            self.clock.setText(clock(self.at()))
        self._edited()

    def _edited(self):
        self.remove.setEnabled(self.picture.chosen is not None)
        self.clear.setEnabled(bool(self.picture.boxes))
        self.zones = []
        self.idle = not self.picture.boxes
        self.ready.emit(False)
        if not self.picture.boxes:
            self._say(L("Aucun filigrane trouvé tout seul"), L("Touchez le logo sur l'image : Cinevo reconnaît sa forme et n'efface que lui."))
            self.studio.stop()
            self.studio.zones = []
            self.studio.show(self.at())
            return
        self.picture.message = L("Effacement en préparation…")
        self.picture.update()
        self.later.start()

    def _learn(self):
        if self.path and self.picture.boxes:
            self.studio.learn(self.picture.boxes, self.mode.currentData(), self.strength.value() / 100, self.at())

    def _learned(self, zones, unsure):
        self.zones = zones
        if unsure:
            self._say(L("Une zone est à vérifier"), L("Rien de fixe n'y a été reconnu : elle sera remplie avec ce qui l'entoure."))
        elif len(self.picture.boxes) > 1:
            self._say(L("{count} emplacements effacés", count=len(self.picture.boxes)), L("Un logo qui change de coin est suivi image par image."))
        else:
            self._say(L("Filigrane effacé"), L("Comparez avec Avant et Après, puis créez la copie."))
        self.ready.emit(True)

    def _shown(self, before, after):
        self.images = tuple(None if a is None else QImage(a.data, a.shape[1], a.shape[0], a.shape[1] * 3, QImage.Format.Format_RGB888).copy()
                            for a in (before, after))
        self._paint()

    # -- affichage

    def _say(self, title, detail, bubble=""):
        self.title.setText(title)
        self.detail.setText(detail)
        self.picture.message = bubble
        self.picture.update()

    def _view(self, before):
        self.showing_before = before
        self.before.setChecked(before)
        self.after.setChecked(not before)
        self._paint()

    def _paint(self):
        before, after = self.images
        self.picture.image = before if self.showing_before or after is None else after
        self.picture.update()

    def _controls(self, on):
        self.picture.locked = not on
        for widget in (self.time, self.before, self.after, self.mode, self.again):
            widget.setEnabled(on)
        self.remove.setEnabled(on and self.picture.chosen is not None)
        self.clear.setEnabled(on and bool(self.picture.boxes))

    def _moved(self, _value):
        self.clock.setText(clock(self.at()))
        self.moving.start()

    def _mode_changed(self, _index):
        self.strength.setVisible(self.mode.currentData() != "erase")
        self._edited()

    def _clear(self):
        self.picture.boxes, self.picture.chosen = [], None
        self._edited()
