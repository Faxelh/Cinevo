"""Reconnaître un morceau : au micro, ou dans une vidéo de l'ordinateur."""

import threading
import time

import numpy as np
from PySide6.QtCore import Qt, QTimer, Signal
from PySide6.QtMultimedia import QAudioFormat, QAudioSource, QMediaDevices
from PySide6.QtWidgets import QFileDialog, QFrame, QHBoxLayout, QLabel, QProgressBar, QPushButton, QVBoxLayout, QWidget

from .. import ffmpeg, fingerprint
from ..i18n import L
from ..util import clock, glyph_icon

KEEP = 16            # secondes gardées
PATIENCE = 15
SAMPLE = np.dtype("<i2")


class RecognizeTab(QWidget):
    answer = Signal(object, float, float)      # résultat, début de l'extrait dans l'écoute, durée de l'extrait

    def __init__(self, window, library):
        super().__init__()
        self.window_ = window
        self.library = library
        self.source = None
        self.path = None
        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 14, 0, 0)
        layout.setSpacing(14)

        hero = QFrame()
        hero.setObjectName("hero")
        box = QVBoxLayout(hero)
        box.setContentsMargins(24, 22, 24, 22)
        box.setSpacing(12)
        self.status = QLabel(L("Touchez pour écouter le morceau qui passe"))
        self.status.setObjectName("section")
        self.status.setWordWrap(True)
        self.status.setTextFormat(Qt.TextFormat.PlainText)
        self.level = QProgressBar()
        self.level.setRange(0, 100)
        self.level.setTextVisible(False)
        self.level.setFixedHeight(6)
        row = QHBoxLayout()
        row.setSpacing(10)
        self.listen_button = QPushButton(L("Écouter"))
        self.listen_button.setObjectName("primary")
        self.listen_button.setMinimumHeight(44)
        self.listen_button.clicked.connect(self.toggle)
        self.file_button = QPushButton(L("Dans une vidéo…"))
        self.file_button.setMinimumHeight(44)
        self.file_button.clicked.connect(self.pick_file)
        row.addWidget(self.listen_button)
        row.addWidget(self.file_button)
        row.addStretch(1)
        box.addWidget(self.status)
        box.addWidget(self.level)
        box.addLayout(row)
        layout.addWidget(hero)

        self.card = QFrame()
        self.card.setObjectName("card")
        inner = QHBoxLayout(self.card)
        inner.setContentsMargins(18, 16, 18, 16)
        text = QVBoxLayout()
        self.title = QLabel()
        self.title.setWordWrap(True)
        self.title.setTextFormat(Qt.TextFormat.PlainText)
        self.title.setStyleSheet("font-size:18px; font-weight:700;")
        self.detail = QLabel()
        self.detail.setObjectName("subtitle")
        text.addWidget(self.title)
        text.addWidget(self.detail)
        inner.addLayout(text, 1)
        play = QPushButton(L("Lire"))
        play.setIcon(glyph_icon("play"))
        play.setMinimumHeight(40)
        play.clicked.connect(lambda: self.window_.play_path(self.path))
        inner.addWidget(play)
        self.card.hide()
        layout.addWidget(self.card)

        self.known = QLabel()
        self.known.setStyleSheet("font-weight:600;")
        self.progress = QProgressBar()
        self.progress.setTextVisible(False)
        self.progress.setFixedHeight(6)
        note = QLabel(L("Chaque morceau de Cinevo est écouté une fois, peu à peu, sur cet ordinateur. Ensuite il est reconnu en "
                        "quelques secondes, même sans Internet. Gardez cette page ouverte pour aller plus vite."))
        note.setObjectName("subtitle")
        note.setWordWrap(True)
        layout.addWidget(self.known)
        layout.addWidget(self.progress)
        layout.addWidget(note)
        layout.addStretch(1)

        self.timer = QTimer(self)
        self.timer.setInterval(100)
        self.timer.timeout.connect(self._tick)
        self.answer.connect(self._answer)
        library.changed.connect(self._show_library)
        self._show_library()

    # -- bibliothèque -----------------------------------------------------

    def showEvent(self, event):
        super().showEvent(event)
        self.library.urgent = True
        self.library.refresh((self.window_.engine.library or {}).get("entries"))
        self._show_library()

    def hideEvent(self, event):
        super().hideEvent(event)
        self.library.urgent = False
        self.stop()

    def _show_library(self):
        count, total = self.library.count, max(self.library.count, self.library.wanted)
        self.known.setText(L("{count} morceaux reconnaissables sur {total}", count=count, total=total))
        self.progress.setRange(0, max(1, total))
        self.progress.setValue(count)
        self.progress.setVisible(self.library.running and count < total)

    # -- micro ------------------------------------------------------------

    def toggle(self):
        if self.source:
            self.stop()
            self.status.setText(L("Touchez pour écouter le morceau qui passe"))
        else:
            self.listen()

    def listen(self):
        device = QMediaDevices.defaultAudioInput()
        if device.isNull():
            self.status.setText(L("Le micro n'est pas disponible."))
            return
        form = QAudioFormat()
        form.setSampleRate(fingerprint.RATE)
        form.setChannelCount(1)
        form.setSampleFormat(QAudioFormat.SampleFormat.Int16)
        if not device.isFormatSupported(form):
            form = device.preferredFormat()          # converti ensuite dans _read
            form.setSampleFormat(QAudioFormat.SampleFormat.Int16)
        self.form = form
        self.source = QAudioSource(device, form, self)
        self.stream = self.source.start()
        if self.stream is None:
            self.source = None
            self.status.setText(L("Le micro n'est pas disponible."))
            return
        self.sound = np.zeros(0, dtype=np.float32)
        self.received = 0
        self.rest = b""
        self.busy = False
        self.confirmation = fingerprint.Confirmation()
        self.began = time.monotonic()
        self.next_try = self.began + 3
        self.card.hide()
        self.listen_button.setText(L("Arrêter"))
        self.file_button.setEnabled(False)
        self.status.setText(L("Écoute en cours…"))
        self.timer.start()

    def stop(self):
        self.timer.stop()
        if self.source:
            self.source.stop()
            self.source.deleteLater()
            self.source = None
        self.level.setValue(0)
        self.listen_button.setText(L("Écouter"))
        self.file_button.setEnabled(True)

    def _read(self):
        data = self.rest + bytes(self.stream.readAll())
        channels, rate = self.form.channelCount(), self.form.sampleRate()
        # Un nombre entier de blocs, pour que la conversion tombe juste.
        block = 2 * channels * (1 if rate == fingerprint.RATE else rate // 100)
        usable = len(data) - len(data) % block
        data, self.rest = data[:usable], data[usable:]
        if not data:
            return
        sound = np.frombuffer(data, dtype=SAMPLE).reshape(-1, channels).mean(axis=1) / 32768
        if rate != fingerprint.RATE:
            sound = resample(sound, rate)
        self.level.setValue(min(100, int(np.abs(sound).max() * 400)))
        self.received += len(sound)
        self.sound = np.concatenate([self.sound, sound.astype(np.float32)])[-KEEP * fingerprint.RATE:]

    def _tick(self):
        if not self.source:
            return
        self._read()
        now = time.monotonic()
        if now >= self.next_try and not self.busy:
            window = self.sound[-12 * fingerprint.RATE:].copy()
            start = (self.received - len(window)) / fingerprint.RATE
            self.busy = True
            threading.Thread(target=self._search, args=(window, start), daemon=True).start()
        elif now - self.began > PATIENCE and not self.busy:
            self.stop()
            self._not_found()

    def _search(self, window, start):
        try:
            found = self.library.find(window)
        except Exception:  # noqa: BLE001
            found = None
        self.answer.emit(found, start, len(window) / fingerprint.RATE)

    def _answer(self, found, start, length):
        if start < 0:                    # son d'un fichier : une seule recherche
            self.file_button.setEnabled(True)
            self.listen_button.setEnabled(True)
            self._show(found, 0) if found else self._not_found()
            return
        self.busy = False
        self.next_try = time.monotonic() + 1.2
        if self.source and found and self.confirmation.accepts(found[4], found[2], found[3], start):
            self.stop()
            self._show(found, length)

    def _show(self, found, length):
        self.path = found[0]
        self.status.setText(L("Morceau reconnu !"))
        self.title.setText(found[1])
        self.detail.setText(L("Dans votre bibliothèque · à {time}", time=clock(max(0, found[3] + length))))
        self.card.show()

    def _not_found(self):
        count, total = self.library.count, self.library.wanted
        self.status.setText(L("Morceau non reconnu. Cinevo connaît {count} de vos {total} morceaux pour l'instant : laissez cette "
                              "page ouverte, puis réessayez.", count=count, total=total) if count < total
                            else L("Ce morceau n'est pas dans votre bibliothèque. Sur téléphone, Cinevo peut aussi demander à "
                                   "l'iPhone ou à Google ; ici, cherchez-le dans « Recherche en ligne »."))

    # -- fichier ----------------------------------------------------------

    def pick_file(self):
        path, _ = QFileDialog.getOpenFileName(self, L("Dans une vidéo…"), "", L("Vidéos et sons") + " (*.mp4 *.mov *.mkv *.webm *.avi *.m4v "
                                              "*.mp3 *.m4a *.wav *.flac *.ogg *.opus)")
        if path:
            self.identify(path)

    def identify(self, path):
        self.card.hide()
        self.file_button.setEnabled(False)
        self.listen_button.setEnabled(False)
        self.status.setText(L("Analyse du son de la vidéo…"))

        def work():
            found = None
            try:
                duration = ffmpeg.probe(path).get("duration") or 0
                # Trois endroits de la vidéo : la musique n'est pas toujours au début.
                for part in (0.5, 0.2, 0.8):
                    sound = ffmpeg.samples(path, max(0, duration * part - 7), 14)
                    found = self.library.find(sound)
                    if found:
                        break
            except Exception:  # noqa: BLE001
                found = None
            self.answer.emit(found, -1.0, 0.0)
        threading.Thread(target=work, daemon=True).start()


def resample(sound, rate):
    """Vers 16 kHz : chaque valeur est la moyenne du son qu'elle remplace (pas de repliement des aigus)."""
    total = np.concatenate([[0.0], np.cumsum(sound)])
    edges = np.arange(int(len(sound) * fingerprint.RATE / rate) + 1) * rate / fingerprint.RATE
    at = np.interp(edges, np.arange(len(total)), total)
    return np.diff(at) * fingerprint.RATE / rate
