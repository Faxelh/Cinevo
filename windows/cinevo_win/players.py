"""Lecteurs vidéo et audio de Cinevo pour Windows.

Vidéo : plein écran, vitesse, volume, sous-titres (fichier à côté, ou choisi), décalage, deuxième
langue, mode apprentissage (pause après chaque réplique), reprise là où l'on s'était arrêté,
vidéo suivante / précédente, raccourcis clavier.
Audio : barre en bas de la fenêtre, file d'attente, aléatoire, répétition.
"""

import os
import random

from PySide6.QtCore import QRectF, QSettings, QSizeF, Qt, QTimer, QUrl, Signal
from PySide6.QtGui import QAction, QColor, QFont, QKeySequence, QShortcut
from PySide6.QtMultimedia import QAudioOutput, QMediaPlayer
from PySide6.QtMultimediaWidgets import QGraphicsVideoItem
from PySide6.QtWidgets import (QFileDialog, QFrame, QGraphicsDropShadowEffect, QGraphicsScene,
                               QGraphicsTextItem, QGraphicsView, QHBoxLayout, QLabel, QMenu, QSlider,
                               QVBoxLayout, QWidget)

from . import subtitles, theme
from .i18n import L
from .util import clock, icon_button

SPEEDS = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]


def _positions():
    return QSettings()


class _VideoView(QGraphicsView):
    """Image de la vidéo et sous-titres par-dessus (dessinés par Cinevo, toujours lisibles)."""
    double_clicked = Signal()
    clicked = Signal()

    def __init__(self):
        super().__init__()
        self.setFrameShape(QFrame.Shape.NoFrame)
        self.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.setBackgroundBrush(QColor("black"))
        self.scene_ = QGraphicsScene(self)
        self.setScene(self.scene_)
        self.video = QGraphicsVideoItem()
        self.scene_.addItem(self.video)
        self.subtitle = self._text_item()
        self.second = self._text_item(top=True)
        self.size_points = int(QSettings().value("subtitleSize", 26))
        self.video.nativeSizeChanged.connect(lambda _s: self._layout())

    def _text_item(self, top=False):
        item = QGraphicsTextItem()
        item.setDefaultTextColor(QColor("#FFDB73" if top else "white"))
        shadow = QGraphicsDropShadowEffect()
        shadow.setBlurRadius(10)
        shadow.setOffset(0, 0)
        shadow.setColor(QColor(0, 0, 0, 255))
        item.setGraphicsEffect(shadow)
        item.setZValue(2)
        self.scene_.addItem(item)
        return item

    def set_texts(self, main, second=""):
        for item, text, ratio in ((self.subtitle, main, 1.0), (self.second, second, 0.85)):
            if not text:
                item.setHtml("")
                continue
            safe = (text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\n", "<br>"))
            item.setHtml(f'<div align="center" style="font-weight:600">{safe}</div>')
        self._layout()

    def _layout(self):
        width, height = max(1, self.viewport().width()), max(1, self.viewport().height())
        self.scene_.setSceneRect(QRectF(0, 0, width, height))
        self.video.setSize(QSizeF(width, height))
        scale = max(0.6, min(1.6, height / 700))
        for item, ratio, top in ((self.subtitle, 1.0, False), (self.second, 0.85, True)):
            font = QFont("Segoe UI", int(self.size_points * ratio * scale))
            font.setWeight(QFont.Weight.DemiBold)
            item.setFont(font)
            item.setTextWidth(width * 0.86)
            item.setPos(width * 0.07, height * 0.05 if top else height - item.boundingRect().height() - height * 0.07)

    def resizeEvent(self, event):
        super().resizeEvent(event)
        self._layout()

    def mouseDoubleClickEvent(self, event):
        self.double_clicked.emit()

    def mousePressEvent(self, event):
        self.clicked.emit()
        super().mousePressEvent(event)


class VideoPlayer(QWidget):
    """Lecteur vidéo plein cadre. open_files(liste, index) lance la lecture."""
    closed = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setObjectName("page")
        self.files = []
        self.index = 0
        self.cues = []
        self.second_cues = []
        self.subtitle_path = None
        self.delay = 0.0
        self.player = QMediaPlayer(self)
        self.audio = QAudioOutput(self)
        self.audio.setVolume(float(QSettings().value("videoVolume", 0.9)))
        self.player.setAudioOutput(self.audio)
        self.view = _VideoView()
        self.player.setVideoOutput(self.view.video)
        self.player.positionChanged.connect(self._position)
        self.player.durationChanged.connect(self._duration)
        self.player.playbackStateChanged.connect(self._state)
        self.player.mediaStatusChanged.connect(self._status)
        self.player.errorOccurred.connect(lambda _e, text: self.title.setText(L("Lecture impossible : {error}", error=text)))
        self._embedded_text = ""
        try:
            self.player.videoSink().subtitleTextChanged.connect(self._embedded)
        except (AttributeError, RuntimeError):
            pass

        self.top = QWidget()
        top = QHBoxLayout(self.top)
        top.setContentsMargins(10, 8, 10, 8)
        back = icon_button("back", L("Fermer"))
        back.clicked.connect(self.close_player)
        self.title = QLabel("")
        self.title.setStyleSheet("font-size:15px; font-weight:600;")
        self.counter = QLabel("")
        self.counter.setObjectName("subtitle")
        top.addWidget(back)
        top.addWidget(self.title, 1)
        top.addWidget(self.counter)
        self.cc = icon_button("cc", L("Sous-titres"))
        self.cc.clicked.connect(self._subtitle_menu)
        self.speed_button = icon_button("speed", L("Vitesse de lecture"))
        self.speed_button.clicked.connect(self._speed_menu)
        top.addWidget(self.speed_button)
        top.addWidget(self.cc)

        self.bar = QWidget()
        bar = QVBoxLayout(self.bar)
        bar.setContentsMargins(14, 4, 14, 10)
        seek_row = QHBoxLayout()
        self.elapsed = QLabel("0:00")
        self.remaining = QLabel("0:00")
        self.seek = QSlider(Qt.Orientation.Horizontal)
        self.seek.setRange(0, 0)
        self.seek.sliderMoved.connect(lambda value: self.player.setPosition(value))
        seek_row.addWidget(self.elapsed)
        seek_row.addWidget(self.seek, 1)
        seek_row.addWidget(self.remaining)
        bar.addLayout(seek_row)
        controls = QHBoxLayout()
        self.prev_button = icon_button("prev", L("Vidéo précédente"), 20)
        self.back10 = icon_button("\uED3C", L("Reculer de 10 s"), 20)
        self.play_button = icon_button("pause", L("Lecture / pause"), 26)
        self.fwd10 = icon_button("\uED3D", L("Avancer de 10 s"), 20)
        self.next_button = icon_button("next", L("Vidéo suivante"), 20)
        self.prev_button.clicked.connect(self.previous)
        self.back10.clicked.connect(lambda: self.skip(-10))
        self.play_button.clicked.connect(self.toggle)
        self.fwd10.clicked.connect(lambda: self.skip(10))
        self.next_button.clicked.connect(self.next)
        self.mute_button = icon_button("volume", L("Son"), 18)
        self.mute_button.clicked.connect(self._toggle_mute)
        self.volume = QSlider(Qt.Orientation.Horizontal)
        self.volume.setRange(0, 100)
        self.volume.setFixedWidth(110)
        self.volume.setValue(int(self.audio.volume() * 100))
        self.volume.valueChanged.connect(self._volume)
        self.full_button = icon_button("full", L("Plein écran"), 18)
        self.full_button.clicked.connect(self.toggle_fullscreen)
        controls.addWidget(self.mute_button)
        controls.addWidget(self.volume)
        controls.addStretch(1)
        for button in (self.prev_button, self.back10, self.play_button, self.fwd10, self.next_button):
            controls.addWidget(button)
        controls.addStretch(1)
        self.speed_label = QLabel("")
        self.speed_label.setObjectName("subtitle")
        controls.addWidget(self.speed_label)
        controls.addWidget(self.full_button)
        bar.addLayout(controls)

        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)
        layout.addWidget(self.top)
        layout.addWidget(self.view, 1)
        layout.addWidget(self.bar)
        self.view.double_clicked.connect(self.toggle_fullscreen)
        self.view.clicked.connect(self.toggle)
        self._shortcuts()
        self._save_timer = QTimer(self)
        self._save_timer.setInterval(5000)
        self._save_timer.timeout.connect(self._save_position)
        self._hide_timer = QTimer(self)
        self._hide_timer.setSingleShot(True)
        self._hide_timer.setInterval(2800)
        self._hide_timer.timeout.connect(self._auto_hide)
        self.setMouseTracking(True)
        self.view.setMouseTracking(True)
        self.view.viewport().setMouseTracking(True)
        self.view.viewport().installEventFilter(self)

    # -- clavier ----------------------------------------------------------

    def _shortcuts(self):
        for key, action in ((Qt.Key.Key_Space, self.toggle), (Qt.Key.Key_K, self.toggle),
                            (Qt.Key.Key_Left, lambda: self.skip(-10)), (Qt.Key.Key_Right, lambda: self.skip(10)),
                            (Qt.Key.Key_J, lambda: self.skip(-10)), (Qt.Key.Key_L, lambda: self.skip(10)),
                            (Qt.Key.Key_Up, lambda: self.volume.setValue(self.volume.value() + 5)),
                            (Qt.Key.Key_Down, lambda: self.volume.setValue(self.volume.value() - 5)),
                            (Qt.Key.Key_F, self.toggle_fullscreen), (Qt.Key.Key_M, self._toggle_mute),
                            (Qt.Key.Key_N, self.next), (Qt.Key.Key_P, self.previous),
                            (Qt.Key.Key_Escape, self._escape)):
            shortcut = QShortcut(QKeySequence(key), self)
            shortcut.setContext(Qt.ShortcutContext.WidgetWithChildrenShortcut)
            shortcut.activated.connect(action)

    def eventFilter(self, obj, event):
        from PySide6.QtCore import QEvent
        if event.type() == QEvent.Type.MouseMove:
            self._show_controls()
        return super().eventFilter(obj, event)

    def _show_controls(self):
        self.top.show()
        self.bar.show()
        self.view.viewport().unsetCursor()
        if self.window().isFullScreen():
            self._hide_timer.start()

    def _auto_hide(self):
        if self.window().isFullScreen() and self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState:
            self.top.hide()
            self.bar.hide()
            self.view.viewport().setCursor(Qt.CursorShape.BlankCursor)

    def _escape(self):
        if self.window().isFullScreen():
            self.toggle_fullscreen()
        else:
            self.close_player()

    # -- lecture ----------------------------------------------------------

    def open_files(self, files, index=0):
        self.files = [f for f in files if f]
        if not self.files:
            return
        self.play_index(max(0, min(index, len(self.files) - 1)))
        self.setFocus()

    def play_index(self, index):
        self._save_position()
        self.index = index
        path = self.files[index]
        self.title.setText(os.path.splitext(os.path.basename(path))[0])
        self.counter.setText(L("{index} sur {count}", index=index + 1, count=len(self.files)) if len(self.files) > 1 else "")
        self.prev_button.setEnabled(index > 0)
        self.next_button.setEnabled(index < len(self.files) - 1)
        self.second_cues = []
        found = subtitles.find(path)
        self.subtitle_path = found[0] if found and QSettings().value("autoSubtitles", True, type=bool) else None
        self.cues = subtitles.load(self.subtitle_path) if self.subtitle_path else []
        self.delay = float(QSettings().value("subdelay/" + path, 0.0))
        self.player.setSource(QUrl.fromLocalFile(path))
        saved = int(_positions().value("pos/" + path, 0))
        if saved > 10_000:
            self._resume_at = saved - 1500
        else:
            self._resume_at = None
        self.player.setPlaybackRate(float(QSettings().value("videoSpeed", 1.0)))
        self._update_speed_label()
        self.player.play()
        self._save_timer.start()

    def _status(self, status):
        if status == QMediaPlayer.MediaStatus.LoadedMedia and getattr(self, "_resume_at", None):
            self.player.setPosition(self._resume_at)
            self._resume_at = None
        elif status == QMediaPlayer.MediaStatus.EndOfMedia:
            _positions().remove("pos/" + self.current())
            if self.index < len(self.files) - 1:
                self.play_index(self.index + 1)

    def current(self):
        return self.files[self.index] if self.files else ""

    def toggle(self):
        if self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState:
            self.player.pause()
        else:
            self.player.play()

    def skip(self, seconds):
        self.player.setPosition(max(0, self.player.position() + int(seconds * 1000)))

    def next(self):
        if self.index < len(self.files) - 1:
            self.play_index(self.index + 1)

    def previous(self):
        if self.player.position() > 5000 or self.index == 0:
            self.player.setPosition(0)
        else:
            self.play_index(self.index - 1)

    def close_player(self):
        self._save_position()
        self._save_timer.stop()
        self.player.stop()
        self.player.setSource(QUrl())
        if self.window().isFullScreen():
            self.toggle_fullscreen()
        self.closed.emit()

    def toggle_fullscreen(self):
        window = self.window()
        if window.isFullScreen():
            window.showNormal()
            self.full_button.setText(theme.ICON["full"])
            self._show_controls()
            self.window().set_sidebar_visible(True) if hasattr(window, "set_sidebar_visible") else None
        else:
            if hasattr(window, "set_sidebar_visible"):
                window.set_sidebar_visible(False)
            window.showFullScreen()
            self.full_button.setText(theme.ICON["exitfull"])
            self._hide_timer.start()

    def _save_position(self):
        path = self.current()
        if not path:
            return
        position, duration = self.player.position(), self.player.duration()
        if duration > 60_000 and 10_000 < position < duration - 20_000:
            _positions().setValue("pos/" + path, position)

    # -- affichage --------------------------------------------------------

    def _position(self, ms):
        if not self.seek.isSliderDown():
            self.seek.setValue(ms)
        self.elapsed.setText(clock(ms / 1000))
        self.remaining.setText("-" + clock((self.player.duration() - ms) / 1000))
        self._refresh_subtitles(ms / 1000)

    def _duration(self, ms):
        self.seek.setRange(0, ms)

    def _state(self, state):
        playing = state == QMediaPlayer.PlaybackState.PlayingState
        self.play_button.setText(theme.ICON["pause" if playing else "play"])

    def _embedded(self, text):
        self._embedded_text = text or ""
        if not self.cues:
            self.view.set_texts(self._embedded_text)

    def _refresh_subtitles(self, seconds):
        if not self.cues and not self.second_cues:
            return
        at = seconds - self.delay
        main = subtitles.text_at(self.cues, at) if self.cues else self._embedded_text
        second = subtitles.text_at(self.second_cues, at) if self.second_cues else ""
        if second == main:
            second = ""
        previous = getattr(self, "_shown", "")
        if main != previous or second != getattr(self, "_shown2", ""):
            # Mode apprentissage : pause quand la réplique disparaît.
            if previous and not main and QSettings().value("pauseAfterCue", False, type=bool) \
                    and self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState:
                self.player.pause()
            self._shown, self._shown2 = main, second
            self.view.set_texts(main, second)

    def _volume(self, value):
        self.audio.setVolume(value / 100)
        self.audio.setMuted(False)
        self.mute_button.setText(theme.ICON["volume" if value else "mute"])
        QSettings().setValue("videoVolume", value / 100)

    def _toggle_mute(self):
        self.audio.setMuted(not self.audio.isMuted())
        self.mute_button.setText(theme.ICON["mute" if self.audio.isMuted() else "volume"])

    def _update_speed_label(self):
        rate = self.player.playbackRate()
        self.speed_label.setText("" if abs(rate - 1) < 0.01 else f"{rate:g}×".replace(".", ","))

    # -- menus ------------------------------------------------------------

    def _speed_menu(self):
        menu = QMenu(self)
        for value in SPEEDS:
            action = menu.addAction(("✓ " if abs(self.player.playbackRate() - value) < 0.01 else "   ") + f"{value:g}×")
            action.triggered.connect(lambda _c=False, v=value: self._set_speed(v))
        menu.exec(self.speed_button.mapToGlobal(self.speed_button.rect().bottomLeft()))

    def _set_speed(self, value):
        self.player.setPlaybackRate(value)
        QSettings().setValue("videoSpeed", value)
        self._update_speed_label()

    def _subtitle_menu(self):
        menu = QMenu(self)
        path = self.current()
        off = menu.addAction(("✓ " if not self.cues else "   ") + L("Désactivés"))
        off.triggered.connect(lambda: self._choose_subtitle(None))
        for found in subtitles.find(path):
            action = menu.addAction(("✓ " if found == self.subtitle_path else "   ") + os.path.basename(found))
            action.triggered.connect(lambda _c=False, f=found: self._choose_subtitle(f))
        menu.addAction(L("Ouvrir un fichier de sous-titres…")).triggered.connect(self._pick_subtitle)
        menu.addSeparator()
        second = menu.addMenu(L("Deuxième langue"))
        second.addAction(L("Aucune")).triggered.connect(lambda: self._choose_second(None))
        for found in subtitles.find(path):
            second.addAction(os.path.basename(found)).triggered.connect(lambda _c=False, f=found: self._choose_second(f))
        menu.addSeparator()
        delay = menu.addMenu(L("Décalage : {value} s", value=f"{self.delay:+.1f}".replace(".", ",")))
        for step in (-1.0, -0.5, -0.1, 0.1, 0.5, 1.0):
            delay.addAction(f"{step:+.1f} s".replace(".", ",")).triggered.connect(lambda _c=False, s=step: self._shift(s))
        delay.addAction(L("Remettre à zéro")).triggered.connect(lambda: self._shift(None))
        size = menu.addMenu(L("Taille du texte"))
        for points in (18, 22, 26, 32, 40):
            size.addAction(("✓ " if points == self.view.size_points else "   ") + str(points)).triggered.connect(
                lambda _c=False, p=points: self._set_size(p))
        learn = QAction(L("Pause après chaque réplique"), menu)
        learn.setCheckable(True)
        learn.setChecked(QSettings().value("pauseAfterCue", False, type=bool))
        learn.toggled.connect(lambda on: QSettings().setValue("pauseAfterCue", on))
        menu.addAction(learn)
        menu.exec(self.cc.mapToGlobal(self.cc.rect().bottomLeft()))

    def _choose_subtitle(self, path):
        self.subtitle_path = path
        self.cues = subtitles.load(path) if path else []
        self._shown = None
        self.view.set_texts("")
        self._refresh_subtitles(self.player.position() / 1000)

    def _choose_second(self, path):
        self.second_cues = subtitles.load(path) if path else []
        self._shown2 = None
        self._refresh_subtitles(self.player.position() / 1000)

    def _pick_subtitle(self):
        path, _ = QFileDialog.getOpenFileName(self, L("Sous-titres"), os.path.dirname(self.current()),
                                              "Sous-titres (*.srt *.vtt)")
        if path:
            self._choose_subtitle(path)

    def _shift(self, step):
        self.delay = 0.0 if step is None else round(self.delay + step, 1)
        key = "subdelay/" + self.current()
        if abs(self.delay) < 0.05:
            QSettings().remove(key)
        else:
            QSettings().setValue(key, self.delay)
        self._shown = None
        self._refresh_subtitles(self.player.position() / 1000)

    def _set_size(self, points):
        self.view.size_points = points
        QSettings().setValue("subtitleSize", points)
        self.view._layout()


class AudioBar(QFrame):
    """Lecteur audio en bas de la fenêtre (file d'attente, aléatoire, répétition)."""

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setObjectName("card")
        self.queue = []
        self.order = []
        self.position = 0
        self.shuffle = QSettings().value("shuffle", False, type=bool)
        self.repeat = QSettings().value("repeat", "off")
        self.player = QMediaPlayer(self)
        self.audio = QAudioOutput(self)
        self.audio.setVolume(float(QSettings().value("audioVolume", 0.8)))
        self.player.setAudioOutput(self.audio)
        self.player.positionChanged.connect(self._tick)
        self.player.durationChanged.connect(lambda ms: self.seek.setRange(0, ms))
        self.player.playbackStateChanged.connect(self._state)
        self.player.mediaStatusChanged.connect(self._status)

        layout = QHBoxLayout(self)
        layout.setContentsMargins(14, 8, 14, 8)
        self.title = QLabel(L("Aucune lecture"))
        self.title.setStyleSheet("font-weight:600;")
        self.title.setMinimumWidth(180)
        self.title.setMaximumWidth(320)
        layout.addWidget(self.title)
        self.shuffle_button = icon_button("shuffle", L("Lecture aléatoire"))
        self.prev_button = icon_button("prev", L("Précédent"))
        self.play_button = icon_button("play", L("Lecture / pause"), 22)
        self.next_button = icon_button("next", L("Suivant"))
        self.repeat_button = icon_button("repeat", L("Répéter"))
        for button in (self.shuffle_button, self.prev_button, self.play_button, self.next_button, self.repeat_button):
            layout.addWidget(button)
        self.shuffle_button.clicked.connect(self._toggle_shuffle)
        self.prev_button.clicked.connect(self.previous)
        self.play_button.clicked.connect(self.toggle)
        self.next_button.clicked.connect(lambda: self.next(manual=True))
        self.repeat_button.clicked.connect(self._cycle_repeat)
        self.elapsed = QLabel("0:00")
        self.seek = QSlider(Qt.Orientation.Horizontal)
        self.seek.sliderMoved.connect(self.player.setPosition)
        self.total = QLabel("0:00")
        layout.addWidget(self.elapsed)
        layout.addWidget(self.seek, 1)
        layout.addWidget(self.total)
        self.volume = QSlider(Qt.Orientation.Horizontal)
        self.volume.setRange(0, 100)
        self.volume.setFixedWidth(90)
        self.volume.setValue(int(self.audio.volume() * 100))
        self.volume.valueChanged.connect(self._volume)
        layout.addWidget(icon_button("volume", L("Volume")))
        layout.addWidget(self.volume)
        self._paint_modes()
        self.hide()

    def play(self, files, index=0):
        self.queue = [f for f in files if f]
        if not self.queue:
            return
        self.order = list(range(len(self.queue)))
        if self.shuffle:
            first = self.order.pop(index)
            random.shuffle(self.order)
            self.order.insert(0, first)
            self.position = 0
        else:
            self.position = index
        self.show()
        self._load()

    def _load(self):
        path = self.queue[self.order[self.position]]
        self.title.setText(os.path.splitext(os.path.basename(path))[0])
        self.title.setToolTip(path)
        self.player.setSource(QUrl.fromLocalFile(path))
        self.player.play()

    def toggle(self):
        if self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState:
            self.player.pause()
        elif self.queue:
            self.player.play()

    def pause(self):
        self.player.pause()

    def next(self, manual=False):
        if not self.queue:
            return
        if self.repeat == "one" and not manual:
            self.player.setPosition(0)
            self.player.play()
            return
        if self.position < len(self.order) - 1:
            self.position += 1
        elif self.repeat == "all" or manual:
            self.position = 0
        else:
            self.player.stop()
            return
        self._load()

    def previous(self):
        if self.player.position() > 4000 or self.position == 0:
            self.player.setPosition(0)
        else:
            self.position -= 1
            self._load()

    def _status(self, status):
        if status == QMediaPlayer.MediaStatus.EndOfMedia:
            self.next()

    def _tick(self, ms):
        if not self.seek.isSliderDown():
            self.seek.setValue(ms)
        self.elapsed.setText(clock(ms / 1000))
        self.total.setText(clock(self.player.duration() / 1000))

    def _state(self, state):
        self.play_button.setText(theme.ICON["pause" if state == QMediaPlayer.PlaybackState.PlayingState else "play"])

    def _volume(self, value):
        self.audio.setVolume(value / 100)
        QSettings().setValue("audioVolume", value / 100)

    def _toggle_shuffle(self):
        self.shuffle = not self.shuffle
        QSettings().setValue("shuffle", self.shuffle)
        self._paint_modes()

    def _cycle_repeat(self):
        self.repeat = {"off": "all", "all": "one", "one": "off"}.get(self.repeat, "off")
        QSettings().setValue("repeat", self.repeat)
        self._paint_modes()

    def _paint_modes(self):
        accent = theme.accent()
        self.shuffle_button.setStyleSheet(f"color:{accent};" if self.shuffle else "")
        self.repeat_button.setText(theme.ICON["repeatone" if self.repeat == "one" else "repeat"])
        self.repeat_button.setStyleSheet(f"color:{accent};" if self.repeat != "off" else "")
