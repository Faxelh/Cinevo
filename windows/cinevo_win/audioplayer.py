"""Lecteur audio de Cinevo pour Windows : barre en bas de la fenêtre et page « Lecture en cours »
(grande pochette, visualiseur, paroles synchronisées, file d'attente, aléatoire, répétition,
minuterie de sommeil, vitesse)."""

import json
import math
import os
import random
import re
import threading
import urllib.parse
import urllib.request

from PySide6.QtCore import QObject, QRectF, QSettings, Qt, QTimer, QUrl, Signal
from PySide6.QtGui import QColor, QFont, QLinearGradient, QPainter, QPainterPath, QPixmap
from PySide6.QtMultimedia import QAudioOutput, QMediaPlayer
from PySide6.QtWidgets import (QFrame, QHBoxLayout, QLabel, QListWidget, QListWidgetItem, QMenu, QPushButton,
                               QSlider, QSplitter, QVBoxLayout, QWidget)

from . import theme
from .i18n import L
from .util import clock, icon_button, placeholder, rounded


def split_title(path):
    """« Artiste - Titre » dans le nom du fichier, comme sur iPhone."""
    name = os.path.splitext(os.path.basename(path))[0]
    for separator in (" - ", " – ", " — "):
        if separator in name:
            artist, title = name.split(separator, 1)
            return artist.strip(), title.strip()
    return "", name


class AudioEngine(QObject):
    """Un seul lecteur audio pour toute l'app."""
    track_changed = Signal(str)
    state_changed = Signal(bool)
    position_changed = Signal(int, int)
    modes_changed = Signal()

    def __init__(self, thumbnails_folder):
        super().__init__()
        self.covers = thumbnails_folder
        self.queue, self.order, self.position = [], [], 0
        self.shuffle = QSettings().value("shuffle", False, type=bool)
        self.repeat = QSettings().value("repeat", "off")
        self.sleep_end = None
        self.player = QMediaPlayer(self)
        self.output = QAudioOutput(self)
        self.output.setVolume(float(QSettings().value("audioVolume", 0.8)))
        self.player.setAudioOutput(self.output)
        self.player.positionChanged.connect(lambda ms: self.position_changed.emit(ms, self.player.duration()))
        self.player.playbackStateChanged.connect(
            lambda s: self.state_changed.emit(s == QMediaPlayer.PlaybackState.PlayingState))
        self.player.mediaStatusChanged.connect(self._status)
        self.levels = [0.0] * 32
        self._buffer_output = None
        try:   # Qt 6.8 et plus : le vrai son, pour le visualiseur
            from PySide6.QtMultimedia import QAudioBufferOutput
            self._buffer_output = QAudioBufferOutput(self)
            self.player.setAudioBufferOutput(self._buffer_output)
            self._buffer_output.audioBufferReceived.connect(self._buffer)
        except (ImportError, AttributeError):
            self._buffer_output = None
        self._sleep_timer = QTimer(self)
        self._sleep_timer.setInterval(15_000)
        self._sleep_timer.timeout.connect(self._check_sleep)

    # -- file ---------------------------------------------------------------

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
            self.position = max(0, min(index, len(self.queue) - 1))
        self._load()

    def current(self):
        return self.queue[self.order[self.position]] if self.queue else ""

    def upcoming(self):
        return [self.queue[i] for i in self.order[self.position + 1:]]

    def jump(self, offset):
        target = self.position + offset
        if 0 <= target < len(self.order):
            self.position = target
            self._load()

    def _load(self):
        self.player.setSource(QUrl.fromLocalFile(self.current()))
        self.player.setPlaybackRate(float(QSettings().value("audioSpeed", 1.0)))
        self.player.play()
        self.track_changed.emit(self.current())

    def toggle(self):
        if self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState:
            self.player.pause()
        elif self.queue:
            self.player.play()

    def pause(self):
        self.player.pause()

    def playing(self):
        return self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState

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
            if self.sleep_end == "end":
                self.sleep_end = None
                self.player.stop()
                return
            self.next()

    def toggle_shuffle(self):
        self.shuffle = not self.shuffle
        QSettings().setValue("shuffle", self.shuffle)
        if self.queue:
            current = self.order[self.position]
            rest = [i for i in range(len(self.queue)) if i != current]
            if self.shuffle:
                random.shuffle(rest)
                self.order, self.position = [current] + rest, 0
            else:
                self.order, self.position = list(range(len(self.queue))), current
        self.modes_changed.emit()

    def cycle_repeat(self):
        self.repeat = {"off": "all", "all": "one", "one": "off"}.get(self.repeat, "off")
        QSettings().setValue("repeat", self.repeat)
        self.modes_changed.emit()

    def set_volume(self, value):
        self.output.setVolume(value / 100)
        QSettings().setValue("audioVolume", value / 100)

    def set_speed(self, value):
        self.player.setPlaybackRate(value)
        QSettings().setValue("audioSpeed", value)

    def set_sleep(self, minutes):
        """Minuterie : 0 = désactivée, -1 = à la fin du morceau, sinon en minutes."""
        import time
        if minutes == 0:
            self.sleep_end = None
            self._sleep_timer.stop()
        elif minutes < 0:
            self.sleep_end = "end"
        else:
            self.sleep_end = time.time() + minutes * 60
            self._sleep_timer.start()
        self.modes_changed.emit()

    def _check_sleep(self):
        import time
        if isinstance(self.sleep_end, float) and time.time() >= self.sleep_end:
            self.sleep_end = None
            self._sleep_timer.stop()
            self.player.pause()
            self.modes_changed.emit()

    # -- visualiseur ------------------------------------------------------------

    def _buffer(self, buffer):
        try:
            import numpy as np
            data = bytes(buffer.constData())
            fmt = buffer.format()
            channels = max(1, fmt.channelCount())
            if fmt.bytesPerSample() == 4:
                samples = np.frombuffer(data, dtype=np.float32)
            else:
                samples = np.frombuffer(data, dtype=np.int16).astype(np.float32) / 32768
            samples = samples[: len(samples) - len(samples) % channels].reshape(-1, channels).mean(axis=1)
            if len(samples) < 256:
                return
            spectrum = np.abs(np.fft.rfft(samples[-1024:] * np.hanning(min(1024, len(samples)))))
            edges = np.logspace(math.log10(2), math.log10(len(spectrum) - 1), 33).astype(int)
            bars = [float(spectrum[edges[i]:max(edges[i] + 1, edges[i + 1])].mean()) for i in range(32)]
            peak = max(bars) or 1
            self.levels = [max(old * 0.7, min(1.0, (value / peak) ** 0.6)) for old, value in zip(self.levels, bars)]
        except Exception:  # noqa: BLE001
            pass

    def real_spectrum(self):
        return self._buffer_output is not None


class Visualizer(QWidget):
    """Barres du spectre (le vrai son si Qt le permet, sinon une animation douce au rythme de la lecture)."""

    def __init__(self, engine):
        super().__init__()
        self.engine = engine
        self.phase = 0.0
        self.setMinimumHeight(70)
        self.timer = QTimer(self)
        self.timer.setInterval(40)
        self.timer.timeout.connect(self._tick)

    def showEvent(self, event):
        self.timer.start()
        super().showEvent(event)

    def hideEvent(self, event):
        self.timer.stop()      # rien ne tourne quand on ne le voit pas (moins de chauffe)
        super().hideEvent(event)

    def _tick(self):
        if not self.engine.real_spectrum() and self.engine.playing():
            self.phase += 0.18
            self.engine.levels = [0.25 + 0.55 * abs(math.sin(self.phase + i * 0.45) * math.cos(self.phase * 0.6 + i * 0.2))
                                  for i in range(32)]
        elif not self.engine.playing():
            self.engine.levels = [v * 0.85 for v in self.engine.levels]
        self.update()

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        levels = self.engine.levels
        count = len(levels)
        gap = 4
        width = (self.width() - gap * (count - 1)) / count
        accent = QColor(theme.accent())
        for i, level in enumerate(levels):
            height = max(4, level * self.height())
            x = i * (width + gap)
            gradient = QLinearGradient(0, self.height() - height, 0, self.height())
            gradient.setColorAt(0, accent.lighter(140))
            gradient.setColorAt(1, accent)
            painter.setBrush(gradient)
            painter.setPen(Qt.PenStyle.NoPen)
            painter.drawRoundedRect(QRectF(x, self.height() - height, width, height), width / 2, width / 2)


def _fetch_lyrics(path):
    """Paroles synchronisées gratuites (LRCLIB), gardées sur le disque. Renvoie [(secondes, ligne)]."""
    artist, title = split_title(path)
    cache = os.path.splitext(path)[0] + ".lrc"
    text = ""
    if os.path.exists(cache):
        with open(cache, encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    else:
        query = urllib.parse.urlencode({"track_name": title, "artist_name": artist} if artist else {"q": title})
        endpoint = "https://lrclib.net/api/get?" if artist else "https://lrclib.net/api/search?"
        try:
            request = urllib.request.Request(endpoint + query, headers={"User-Agent": "Cinevo Windows"})
            with urllib.request.urlopen(request, timeout=10) as response:
                data = json.loads(response.read().decode("utf-8"))
            if isinstance(data, list):
                data = next((d for d in data if d.get("syncedLyrics")), data[0] if data else {})
            text = data.get("syncedLyrics") or data.get("plainLyrics") or ""
            if text:
                try:
                    with open(cache, "w", encoding="utf-8") as handle:
                        handle.write(text)
                except OSError:
                    pass
        except Exception:  # noqa: BLE001
            text = ""
    lines = []
    for raw in text.splitlines():
        stamps = re.findall(r"\[(\d+):(\d+(?:\.\d+)?)\]", raw)
        words = re.sub(r"\[[^\]]*\]", "", raw).strip()
        if stamps:
            for m, s in stamps:
                lines.append((int(m) * 60 + float(s), words))
        elif words:
            lines.append((-1.0, words))
    lines.sort(key=lambda item: item[0])
    return lines


class NowPlaying(QWidget):
    """Page « Lecture en cours »."""
    lyrics_ready = Signal(str, list)

    def __init__(self, window, engine):
        super().__init__()
        self.window_ = window
        self.engine = engine
        self.setObjectName("page")
        self.lyrics = []
        layout = QHBoxLayout(self)
        layout.setContentsMargins(34, 24, 34, 20)
        left = QVBoxLayout()
        back = QPushButton("  " + L("Fermer"))
        back.setFixedWidth(120)
        back.clicked.connect(window.close_now_playing)
        left.addWidget(back)
        self.cover = QLabel()
        self.cover.setFixedSize(360, 360)
        self.cover.setAlignment(Qt.AlignmentFlag.AlignCenter)
        left.addWidget(self.cover, 0, Qt.AlignmentFlag.AlignHCenter)
        self.title = QLabel("")
        self.title.setStyleSheet("font-size:24px; font-weight:700;")
        self.title.setWordWrap(True)
        self.artist = QLabel("")
        self.artist.setObjectName("subtitle")
        self.artist.setStyleSheet("font-size:16px;")
        left.addWidget(self.title)
        left.addWidget(self.artist)
        self.visualizer = Visualizer(engine)
        left.addWidget(self.visualizer)
        seek_row = QHBoxLayout()
        self.elapsed = QLabel("0:00")
        self.total = QLabel("0:00")
        self.seek = QSlider(Qt.Orientation.Horizontal)
        self.seek.sliderMoved.connect(engine.player.setPosition)
        seek_row.addWidget(self.elapsed)
        seek_row.addWidget(self.seek, 1)
        seek_row.addWidget(self.total)
        left.addLayout(seek_row)
        controls = QHBoxLayout()
        self.shuffle = icon_button("shuffle", L("Lecture aléatoire"), 20)
        self.prev = icon_button("prev", L("Précédent"), 24)
        self.play = icon_button("play", L("Lecture / pause"), 34)
        self.next = icon_button("next", L("Suivant"), 24)
        self.repeat = icon_button("repeat", L("Répéter"), 20)
        self.more = icon_button("\uE712", L("Plus"), 20)
        controls.addStretch(1)
        for button in (self.shuffle, self.prev, self.play, self.next, self.repeat, self.more):
            controls.addWidget(button)
        controls.addStretch(1)
        left.addLayout(controls)
        self.shuffle.clicked.connect(engine.toggle_shuffle)
        self.prev.clicked.connect(engine.previous)
        self.play.clicked.connect(engine.toggle)
        self.next.clicked.connect(lambda: engine.next(manual=True))
        self.repeat.clicked.connect(engine.cycle_repeat)
        self.more.clicked.connect(self._more_menu)
        left.addStretch(1)
        layout.addLayout(left, 0)

        right = QSplitter(Qt.Orientation.Vertical)
        lyrics_box = QWidget()
        lyrics_layout = QVBoxLayout(lyrics_box)
        lyrics_title = QLabel(L("Paroles"))
        lyrics_title.setStyleSheet("font-size:18px; font-weight:700;")
        self.lyrics_view = QListWidget()
        self.lyrics_view.setWordWrap(True)
        self.lyrics_view.setStyleSheet("QListWidget::item { padding: 6px; font-size: 17px; }")
        lyrics_layout.addWidget(lyrics_title)
        lyrics_layout.addWidget(self.lyrics_view, 1)
        queue_box = QWidget()
        queue_layout = QVBoxLayout(queue_box)
        queue_title = QLabel(L("À suivre"))
        queue_title.setStyleSheet("font-size:18px; font-weight:700;")
        self.queue_view = QListWidget()
        self.queue_view.itemDoubleClicked.connect(lambda item: engine.jump(self.queue_view.row(item) + 1))
        queue_layout.addWidget(queue_title)
        queue_layout.addWidget(self.queue_view, 1)
        right.addWidget(lyrics_box)
        right.addWidget(queue_box)
        right.setSizes([520, 260])
        layout.addWidget(right, 1)

        engine.track_changed.connect(self._track)
        engine.state_changed.connect(lambda on: self.play.setText(theme.ICON["pause" if on else "play"]))
        engine.position_changed.connect(self._tick)
        engine.modes_changed.connect(self._modes)
        self.lyrics_ready.connect(self._lyrics)
        self._modes()

    def _track(self, path):
        artist, title = split_title(path)
        self.title.setText(title)
        self.artist.setText(artist or L("Artiste inconnu"))
        self._cover(path)
        self.queue_view.clear()
        for item in self.engine.upcoming()[:200]:
            a, t = split_title(item)
            self.queue_view.addItem(f"{t}  ·  {a}" if a else t)
        self.lyrics = []
        self.lyrics_view.clear()
        self.lyrics_view.addItem(L("Recherche des paroles…"))
        threading.Thread(target=lambda: self.lyrics_ready.emit(path, _fetch_lyrics(path)), daemon=True).start()

    def _cover(self, path):
        from . import ffmpeg
        image = None
        if ffmpeg.available():
            found = ffmpeg.cover(path, self.engine.covers)
            if found:
                image = QPixmap(found)
        if image and not image.isNull():
            self.cover.setPixmap(rounded(image, 360, 360, 24))
        else:
            self.cover.setPixmap(placeholder(360, 360, audio=True))

    def _lyrics(self, path, lines):
        if path != self.engine.current():
            return
        self.lyrics = lines
        self.lyrics_view.clear()
        if not lines:
            self.lyrics_view.addItem(L("Paroles introuvables pour ce morceau."))
            return
        for _time, words in lines:
            item = QListWidgetItem(words or "♪")
            item.setTextAlignment(Qt.AlignmentFlag.AlignHCenter)
            self.lyrics_view.addItem(item)

    def _tick(self, ms, duration):
        if not self.seek.isSliderDown():
            self.seek.setRange(0, duration)
            self.seek.setValue(ms)
        self.elapsed.setText(clock(ms / 1000))
        self.total.setText(clock(duration / 1000))
        if self.lyrics and self.lyrics[0][0] >= 0:
            now = ms / 1000
            current = max((i for i, (t, _w) in enumerate(self.lyrics) if t <= now + 0.2), default=-1)
            if current >= 0 and current != self.lyrics_view.currentRow():
                self.lyrics_view.setCurrentRow(current)
                self.lyrics_view.scrollToItem(self.lyrics_view.item(current), QListWidget.ScrollHint.PositionAtCenter)

    def _modes(self):
        accent = theme.accent()
        self.shuffle.setStyleSheet(f"color:{accent};" if self.engine.shuffle else "")
        self.repeat.setText(theme.ICON["repeatone" if self.engine.repeat == "one" else "repeat"])
        self.repeat.setStyleSheet(f"color:{accent};" if self.engine.repeat != "off" else "")

    def _more_menu(self):
        menu = QMenu(self)
        speed = menu.addMenu(L("Vitesse de lecture"))
        for value in (0.75, 1.0, 1.25, 1.5, 2.0):
            speed.addAction(f"{value:g}×".replace(".", ",")).triggered.connect(lambda _c=False, v=value: self.engine.set_speed(v))
        sleep = menu.addMenu(L("Minuterie"))
        sleep.addAction(L("Désactivée")).triggered.connect(lambda: self.engine.set_sleep(0))
        sleep.addAction(L("Fin du morceau")).triggered.connect(lambda: self.engine.set_sleep(-1))
        for minutes in (15, 30, 45, 60, 90):
            sleep.addAction(L("{n} min", n=minutes)).triggered.connect(lambda _c=False, m=minutes: self.engine.set_sleep(m))
        menu.addAction(L("Afficher dans l'Explorateur")).triggered.connect(
            lambda: __import__("cinevo_win.pages.library", fromlist=["reveal"]).reveal(self.engine.current()))
        menu.exec(self.more.mapToGlobal(self.more.rect().bottomLeft()))


class AudioBar(QFrame):
    """Barre audio en bas de la fenêtre ; un clic sur le titre ouvre « Lecture en cours »."""

    def __init__(self, window, engine):
        super().__init__()
        self.setObjectName("card")
        self.window_ = window
        self.engine = engine
        layout = QHBoxLayout(self)
        layout.setContentsMargins(12, 8, 14, 8)
        self.cover = QLabel()
        self.cover.setFixedSize(46, 46)
        layout.addWidget(self.cover)
        texts = QVBoxLayout()
        self.title = QPushButton(L("Aucune lecture"))
        self.title.setFlat(True)
        self.title.setStyleSheet("text-align:left; font-weight:600; border:none; background:transparent; padding:0;")
        self.title.setCursor(Qt.CursorShape.PointingHandCursor)
        self.title.clicked.connect(window.open_now_playing)
        self.artist = QLabel("")
        self.artist.setObjectName("subtitle")
        texts.addWidget(self.title)
        texts.addWidget(self.artist)
        holder = QWidget()
        holder.setLayout(texts)
        holder.setFixedWidth(260)
        layout.addWidget(holder)
        self.shuffle = icon_button("shuffle", L("Lecture aléatoire"))
        self.prev = icon_button("prev", L("Précédent"))
        self.play = icon_button("play", L("Lecture / pause"), 22)
        self.next = icon_button("next", L("Suivant"))
        self.repeat = icon_button("repeat", L("Répéter"))
        for button in (self.shuffle, self.prev, self.play, self.next, self.repeat):
            layout.addWidget(button)
        self.elapsed = QLabel("0:00")
        self.seek = QSlider(Qt.Orientation.Horizontal)
        self.seek.sliderMoved.connect(engine.player.setPosition)
        self.total = QLabel("0:00")
        layout.addWidget(self.elapsed)
        layout.addWidget(self.seek, 1)
        layout.addWidget(self.total)
        layout.addWidget(icon_button("volume", L("Volume")))
        self.volume = QSlider(Qt.Orientation.Horizontal)
        self.volume.setRange(0, 100)
        self.volume.setFixedWidth(90)
        self.volume.setValue(int(engine.output.volume() * 100))
        self.volume.valueChanged.connect(engine.set_volume)
        layout.addWidget(self.volume)
        expand = icon_button("\uE740", L("Lecture en cours"))
        expand.clicked.connect(window.open_now_playing)
        layout.addWidget(expand)
        self.shuffle.clicked.connect(engine.toggle_shuffle)
        self.prev.clicked.connect(engine.previous)
        self.play.clicked.connect(engine.toggle)
        self.next.clicked.connect(lambda: engine.next(manual=True))
        self.repeat.clicked.connect(engine.cycle_repeat)
        engine.track_changed.connect(self._track)
        engine.state_changed.connect(lambda on: self.play.setText(theme.ICON["pause" if on else "play"]))
        engine.position_changed.connect(self._tick)
        engine.modes_changed.connect(self._modes)
        self._modes()
        self.hide()

    def _track(self, path):
        artist, title = split_title(path)
        self.title.setText(title)
        self.title.setToolTip(path)
        self.artist.setText(artist)
        from . import ffmpeg
        found = ffmpeg.cover(path, self.engine.covers) if ffmpeg.available() else None
        pixmap = QPixmap(found) if found else None
        self.cover.setPixmap(rounded(pixmap, 46, 46, 8) if pixmap and not pixmap.isNull() else placeholder(46, 46, True))
        self.show()

    def _tick(self, ms, duration):
        if not self.seek.isSliderDown():
            self.seek.setRange(0, duration)
            self.seek.setValue(ms)
        self.elapsed.setText(clock(ms / 1000))
        self.total.setText(clock(duration / 1000))

    def _modes(self):
        accent = theme.accent()
        self.shuffle.setStyleSheet(f"color:{accent};" if self.engine.shuffle else "")
        self.repeat.setText(theme.ICON["repeatone" if self.engine.repeat == "one" else "repeat"])
        self.repeat.setStyleSheet(f"color:{accent};" if self.engine.repeat != "off" else "")
