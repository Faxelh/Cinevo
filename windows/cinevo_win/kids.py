"""Espace enfant : seulement les vidéos choisies, pendant la durée choisie ; un code pour en sortir.
Gardé quand Cinevo est fermé : le rouvrir ramène dans l'Espace enfant."""

import json
import math
import os
import secrets
import time

from PySide6.QtCore import QSettings, QSize, Qt, QTimer, QUrl, Signal
from PySide6.QtGui import QIcon
from PySide6.QtMultimedia import QAudioOutput, QMediaPlayer
from PySide6.QtMultimediaWidgets import QVideoWidget
from PySide6.QtWidgets import (QDialog, QHBoxLayout, QLabel, QLineEdit, QListWidget, QListWidgetItem, QPushButton, QSlider,
                               QStackedWidget, QVBoxLayout, QWidget)

from faxel.core import kids as rules

from .i18n import L
from .util import found, placeholder, plain, rounded

SKY = ("QWidget#kids { background: qlineargradient(x1:0,y1:0,x2:0,y2:1, stop:0 #2973F2, stop:1 #7340D9); }"
       "QLabel { color:white; background:transparent; }"
       "QPushButton { color:white; background:rgba(255,255,255,0.22); border:none; border-radius:18px; padding:10px 20px; font-size:17px; font-weight:700; }"
       "QPushButton:hover { background:rgba(255,255,255,0.36); }"
       "QListWidget { background:transparent; border:none; color:white; font-size:16px; font-weight:700; }"
       "QListWidget::item:selected, QListWidget::item:hover { background:rgba(255,255,255,0.18); border-radius:16px; color:white; }")


class KidsState:
    """Réglages et temps, gardés d'une ouverture à l'autre."""

    def __init__(self):
        try:
            data = json.loads(QSettings().value("kids/space", "{}"))
        except (TypeError, ValueError):
            data = {}
        data = data if isinstance(data, dict) else {}
        self.items = [i for i in data.get("items") or [] if isinstance(i, dict) and i.get("path")]
        self.limit, self.watched = int(data.get("limit", 30)), float(data.get("watched") or 0)
        self.active, self.fails, self.blocked = data.get("active") is True, int(data.get("fails") or 0), float(data.get("blocked") or 0)
        self.salt, self.digest = data.get("salt") or "", data.get("digest") or ""
        self.rescue = data.get("rescue") or ["", ""]
        self._saved = 0.0

    def save(self):
        self._saved = time.monotonic()
        QSettings().setValue("kids/space", json.dumps({key: value for key, value in vars(self).items() if not key.startswith("_")}, ensure_ascii=False))

    @property
    def left(self):
        return rules.remaining(self.limit, self.watched)

    def set_code(self, code):
        """Renvoie un code de secours, montré une seule fois."""
        self.salt, self.digest = rules.lock(code)
        spare = f"{secrets.randbelow(10 ** 8):08d}"
        self.rescue = list(rules.lock(spare))
        self.fails, self.blocked = 0, 0.0
        self.save()
        return spare

    def blocked_for(self):
        return max(0, math.ceil(self.blocked - time.time()))

    def leave(self, code):
        if self.blocked_for():
            return False
        if not (rules.opens(code, self.salt, self.digest) or rules.opens(code, *self.rescue)):
            self.fails += 1
            self.blocked = time.time() + rules.wait(self.fails)
            self.save()
            return False
        self.active, self.fails, self.blocked = False, 0, 0.0
        self.save()
        return True

    def start(self):
        self.watched, self.active = 0.0, True
        self.save()

    def watch(self, gap):
        self.watched += rules.counted(gap)
        if time.monotonic() - self._saved > 5 or self.left == 0:
            self.save()
        return self.left == 0


class KidsWindow(QWidget):
    """Tout l'écran, à la place de Cinevo."""
    left = Signal()

    def __init__(self, state, thumbnails=None):
        super().__init__(None, Qt.WindowType.Window | Qt.WindowType.FramelessWindowHint | Qt.WindowType.WindowStaysOnTopHint)
        self.state, self.thumbnails, self._free = state, thumbnails, False
        self.setWindowTitle("Cinevo")
        self.setObjectName("kids")
        self.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
        self.setStyleSheet(SKY)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(34, 26, 34, 26)
        top = QHBoxLayout()
        self.time = QLabel()
        self.time.setStyleSheet("font-size:20px; font-weight:700;")
        self.home = QPushButton(L("Retour aux vidéos"))
        self.home.clicked.connect(self._grid)
        self.lock = QPushButton("🔒")
        self.lock.setToolTip(L("Quitter l'Espace enfant"))
        self.lock.clicked.connect(self._ask)
        top.addWidget(self.home)
        top.addWidget(self.time)
        top.addStretch(1)
        top.addWidget(self.lock)
        layout.addLayout(top)
        self.stack = QStackedWidget()
        layout.addWidget(self.stack, 1)
        self.list = QListWidget()
        self.list.setViewMode(QListWidget.ViewMode.IconMode)
        self.list.setResizeMode(QListWidget.ResizeMode.Adjust)
        self.list.setMovement(QListWidget.Movement.Static)
        self.list.setIconSize(QSize(240, 135))
        self.list.setGridSize(QSize(270, 200))
        self.list.setWordWrap(True)
        self.list.itemClicked.connect(self._play)
        self.stack.addWidget(self.list)
        watch = QWidget()
        box = QVBoxLayout(watch)
        box.setContentsMargins(0, 8, 0, 0)
        self.view = QVideoWidget()
        box.addWidget(self.view, 1)
        row = QHBoxLayout()
        self.pause = QPushButton("⏸")
        self.pause.clicked.connect(self._toggle)
        self.seek = QSlider(Qt.Orientation.Horizontal)
        row.addWidget(self.pause)
        row.addWidget(self.seek, 1)
        box.addLayout(row)
        self.stack.addWidget(watch)
        over = QLabel("🌙\n" + L("C'est fini pour aujourd'hui !"))
        over.setAlignment(Qt.AlignmentFlag.AlignCenter)
        over.setStyleSheet("font-size:34px; font-weight:800;")
        self.stack.addWidget(over)
        self.player, self.audio = QMediaPlayer(self), QAudioOutput(self)
        self.player.setAudioOutput(self.audio)
        self.player.setVideoOutput(self.view)
        self.player.durationChanged.connect(lambda ms: self.seek.setRange(0, ms))
        self.player.positionChanged.connect(lambda ms: None if self.seek.isSliderDown() else self.seek.setValue(ms))
        self.seek.sliderMoved.connect(self.player.setPosition)
        self.player.mediaStatusChanged.connect(lambda s: self._grid() if s == QMediaPlayer.MediaStatus.EndOfMedia else None)
        self._last = time.monotonic()
        self._timer = QTimer(self)
        self._timer.setInterval(1000)
        self._timer.timeout.connect(self._beat)
        self._fill()
        self._grid()

    def open(self):
        self.showFullScreen()
        self.raise_()
        self.activateWindow()
        self._timer.start()

    def _fill(self):
        for item in self.state.items:
            if not os.path.isfile(item["path"]):
                continue
            pixmap = self.thumbnails.get(item.get("thumbnail") or "") if self.thumbnails else None
            row = QListWidgetItem(QIcon(rounded(pixmap, 240, 135, 16) if pixmap else placeholder(240, 135, False)), item.get("title") or "")
            row.setData(Qt.ItemDataRole.UserRole, item["path"])
            row.setTextAlignment(Qt.AlignmentFlag.AlignHCenter)
            self.list.addItem(row)

    def _grid(self):
        self.player.stop()
        over = self.state.left == 0
        self.stack.setCurrentIndex(2 if over else 0)
        self.home.hide()
        self._paint()

    def _paint(self):
        left = self.state.left
        self.time.setText(f"⏱ {math.ceil(left / 60)} min" if left else "")

    def _play(self, row):
        self.player.setSource(QUrl.fromLocalFile(row.data(Qt.ItemDataRole.UserRole)))
        self.stack.setCurrentIndex(1)
        self.home.show()
        self.player.play()
        self.pause.setText("⏸")

    def _toggle(self):
        playing = self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState
        self.player.pause() if playing else self.player.play()
        self.pause.setText("▶" if playing else "⏸")

    def _beat(self):
        now = time.monotonic()
        gap, self._last = now - self._last, now
        if self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState and self.state.watch(gap):
            self._grid()
        self._paint()

    def _ask(self):
        dialog = KidsExit(self.state, self)
        if dialog.exec():
            self.release()
            self.left.emit()

    def release(self):
        self._timer.stop()
        self.player.stop()
        self._free = True
        self.close()

    def closeEvent(self, event):
        # Alt+F4 ne sort pas de l'Espace enfant.
        event.accept() if self._free else event.ignore()


class KidsExit(QDialog):
    def __init__(self, state, parent):
        super().__init__(parent)
        self.state = state
        self.setWindowTitle(L("Espace enfant"))
        self.setStyleSheet("QDialog { background:#26304f; } QLineEdit { padding:10px; font-size:18px; border-radius:10px; background:white; color:black; }")
        layout = QVBoxLayout(self)
        layout.setContentsMargins(26, 24, 26, 22)
        layout.setSpacing(12)
        layout.addWidget(QLabel(L("Code des parents (ou code de secours)")))
        self.code = QLineEdit()
        self.code.setEchoMode(QLineEdit.EchoMode.Password)
        self.code.setMaxLength(8)
        self.code.returnPressed.connect(self._try)
        layout.addWidget(self.code)
        self.message = QLabel()
        layout.addWidget(self.message)
        row = QHBoxLayout()
        cancel, go = QPushButton(L("Annuler")), QPushButton(L("Quitter l'Espace enfant"))
        cancel.clicked.connect(self.reject)
        cancel.setAutoDefault(False)
        go.clicked.connect(self._try)
        row.addWidget(cancel)
        row.addWidget(go)
        layout.addLayout(row)
        self._timer = QTimer(self)
        self._timer.setInterval(1000)
        self._timer.timeout.connect(self._paint)
        self._timer.start()
        self._paint()

    def _paint(self):
        left = self.state.blocked_for()
        self.code.setEnabled(not left)
        if left:
            self.message.setText(L("Trop d'essais. Attendez {n} s.", n=left))
        elif self.message.text() != L("Ce n'est pas le bon code."):
            self.message.clear()

    def _try(self):
        if rules.valid_code(self.code.text()) and self.state.leave(self.code.text()):
            self.accept()
            return
        self.code.clear()
        self.message.setText(L("Ce n'est pas le bon code."))
        self._paint()


class KidsSetup(QDialog):
    """Réglages › Bibliothèque et stockage › Espace enfant."""

    def __init__(self, window):
        super().__init__(window)
        self.window_, self.state = window, KidsState()
        self.setWindowTitle(L("Espace enfant"))
        self.resize(620, 640)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(24, 22, 24, 20)
        layout.setSpacing(10)
        layout.addWidget(QLabel(L("Vidéos autorisées")))
        self.filter = QLineEdit()
        self.filter.setPlaceholderText(L("Filtrer la liste"))
        self.filter.textChanged.connect(self._filter)
        layout.addWidget(self.filter)
        self.list = QListWidget()
        chosen = {item["path"] for item in self.state.items}
        library = window.engine.library or {}
        hidden = {item.get("filepath") for item in library.get("vault") or []}
        for entry in library.get("entries") or []:
            path = entry.get("filepath") or ""
            if entry.get("media_type") == "audio" or not entry.get("exists", True) or path in hidden or not path:
                continue
            row = QListWidgetItem(entry.get("title") or os.path.basename(path))
            row.setFlags(Qt.ItemFlag.ItemIsEnabled | Qt.ItemFlag.ItemIsUserCheckable)
            row.setCheckState(Qt.CheckState.Checked if path in chosen else Qt.CheckState.Unchecked)
            row.setData(Qt.ItemDataRole.UserRole, entry)
            self.list.addItem(row)
        self.list.itemChanged.connect(lambda _i: self._paint())
        layout.addWidget(self.list, 1)
        from PySide6.QtWidgets import QComboBox, QFormLayout
        form = QFormLayout()
        self.limit = QComboBox()
        for minutes in (15, 30, 45, 60, 90, 120):
            self.limit.addItem(f"{minutes} min", minutes)
        self.limit.addItem(L("Sans limite"), 0)
        self.limit.setCurrentIndex(max(0, self.limit.findData(self.state.limit)))
        form.addRow(L("Durée"), self.limit)
        self.code, self.again = QLineEdit(), QLineEdit()
        for field in (self.code, self.again):
            field.setEchoMode(QLineEdit.EchoMode.Password)
            field.setMaxLength(8)
            field.textChanged.connect(lambda _t: self._paint())
        form.addRow(L("Nouveau code (facultatif)") if self.state.digest else L("Code des parents (4 à 8 chiffres)"), self.code)
        form.addRow(L("Répétez le code"), self.again)
        layout.addLayout(form)
        hint = QLabel(L("L'enfant ne voit que ces vidéos, même si Cinevo est fermé puis rouvert. Seul le temps passé à regarder compte. "
                        "Windows permet toujours de passer à un autre programme : pour l'empêcher, utilisez un compte enfant Windows."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        layout.addWidget(hint)
        self.go = QPushButton(L("Ouvrir l'Espace enfant"))
        self.go.setObjectName("primary")
        self.go.clicked.connect(self._start)
        layout.addWidget(self.go)
        self._paint()

    def _filter(self, text):
        words = plain(text).split()
        for i in range(self.list.count()):
            row = self.list.item(i)
            row.setHidden(not found(row.data(Qt.ItemDataRole.UserRole), words))

    def _chosen(self):
        rows = (self.list.item(i) for i in range(self.list.count()))
        return [row.data(Qt.ItemDataRole.UserRole) for row in rows if row.checkState() == Qt.CheckState.Checked]

    def _paint(self):
        new = not self.state.digest or bool(self.code.text())
        self.again.setEnabled(new)
        self.go.setEnabled(bool(self._chosen()) and (not new or rules.valid_code(self.code.text()) and self.code.text() == self.again.text()))

    def _start(self):
        state = self.state
        state.items = [{"path": e["filepath"], "title": e.get("title") or "", "thumbnail": e.get("thumbnail") or ""} for e in self._chosen()]
        state.limit = self.limit.currentData()
        if self.code.text():
            spare = state.set_code(self.code.text())
            from PySide6.QtWidgets import QMessageBox
            QMessageBox.information(self, L("Code de secours"), L("Notez ce code de secours : {code}. Il ouvre aussi l'Espace enfant si vous oubliez le vôtre. Il ne sera plus montré.", code=spare))
        self.accept()
        self.window_.open_kids(state)
