"""Lecteur vidéo de Cinevo pour Windows, façon plateforme de streaming.

Commandes posées sur l'image (elles s'effacent pendant la lecture), gros boutons au centre,
barre de lecture avec l'heure au survol, « Passer le récapitulatif » / « Passer l'intro »
(empreinte sonore), épisode suivant avec compte à rebours, sous-titres (fichier, pistes intégrées,
deuxième langue, décalage, synchronisation automatique, taille, mode apprentissage), pistes audio,
vitesse, capture d'image, mini-lecteur flottant toujours au premier plan, reprise, raccourcis.
"""

import os
import threading
import time

from PySide6.QtCore import QEvent, QLocale, QPoint, QRectF, QSettings, QSizeF, QStandardPaths, Qt, QTimer, QUrl, Signal
from PySide6.QtGui import QAction, QColor, QFont, QKeySequence, QLinearGradient, QPainter, QShortcut
from PySide6.QtMultimedia import QAudioOutput, QMediaMetaData, QMediaPlayer
from PySide6.QtMultimediaWidgets import QGraphicsVideoItem, QVideoWidget
from PySide6.QtWidgets import (QFileDialog, QFrame, QGraphicsDropShadowEffect, QGraphicsRectItem, QGraphicsScene, QGraphicsTextItem,
                               QGraphicsView, QHBoxLayout, QLabel, QMenu, QPushButton, QSlider, QToolTip,
                               QVBoxLayout, QWidget)

from faxel.core import recall

from . import series, subtitles, theme, voiceover
from .i18n import L
from .util import clock

SPEEDS = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]


def _glyph_button(glyph, tip, size=20, box=44, round_=True, parent=None):
    button = QPushButton(theme.ICON.get(glyph, glyph), parent)
    button.setFont(theme.icon_font(size))
    button.setToolTip(tip)
    button.setFixedSize(box, box)
    button.setCursor(Qt.CursorShape.PointingHandCursor)
    radius = box // 2 if round_ else 8
    button.setStyleSheet(f"""
        QPushButton {{ background: rgba(255,255,255,0.0); color: white; border: none; border-radius: {radius}px; }}
        QPushButton:hover {{ background: rgba(255,255,255,0.16); }}
        QPushButton:pressed {{ background: rgba(255,255,255,0.28); }}""")
    return button


class _Seek(QSlider):
    """Barre de lecture : clic n'importe où pour y aller, heure affichée au survol."""
    hovered = Signal(int, QPoint)

    def __init__(self):
        super().__init__(Qt.Orientation.Horizontal)
        self.setMouseTracking(True)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.marks = []   # (début, fin) en ms : intro, récapitulatif
        self.setStyleSheet(f"""
            QSlider::groove:horizontal {{ height: 5px; background: rgba(255,255,255,0.28); border-radius: 2px; }}
            QSlider::sub-page:horizontal {{ background: {theme.accent()}; border-radius: 2px; }}
            QSlider::handle:horizontal {{ background: white; width: 15px; margin: -6px 0; border-radius: 7px; }}""")

    def _value_at(self, x):
        span = max(1, self.width())
        return int(self.minimum() + (self.maximum() - self.minimum()) * max(0, min(x, span)) / span)

    def mousePressEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            value = self._value_at(event.position().x())
            self.setValue(value)
            self.sliderMoved.emit(value)
        super().mousePressEvent(event)

    def mouseMoveEvent(self, event):
        self.hovered.emit(self._value_at(event.position().x()), event.globalPosition().toPoint())
        super().mouseMoveEvent(event)


class _Overlay(QWidget):
    """Fond dégradé derrière les commandes du haut et du bas (lisibles sur une image claire)."""

    def __init__(self, top, parent=None):
        super().__init__(parent)
        self.top = top
        self.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, False)

    def paintEvent(self, event):
        painter = QPainter(self)
        gradient = QLinearGradient(0, 0, 0, self.height())
        dark, clear = QColor(0, 0, 0, 190), QColor(0, 0, 0, 0)
        gradient.setColorAt(0, dark if self.top else clear)
        gradient.setColorAt(1, clear if self.top else dark)
        painter.fillRect(self.rect(), gradient)


def _safe(text):
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\n", "<br>")


class _VideoView(QGraphicsView):
    double_clicked = Signal()
    clicked = Signal()
    moved = Signal()

    def __init__(self):
        super().__init__()
        self.setFrameShape(QFrame.Shape.NoFrame)
        self.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.setBackgroundBrush(QColor("black"))
        self.setMouseTracking(True)
        self.scene_ = QGraphicsScene(self)
        self.setScene(self.scene_)
        self.video = QGraphicsVideoItem()
        self.scene_.addItem(self.video)
        self.shade = QGraphicsRectItem()             # posé sur l'image, sous les sous-titres
        self.shade.setBrush(QColor(0, 0, 0, 184))
        self.shade.setPen(Qt.PenStyle.NoPen)
        self.shade.setZValue(1)
        self.shade.hide()
        self.scene_.addItem(self.shade)
        self.subtitle = self._text_item()
        self.second = self._text_item(top=True)
        self.size_points = int(QSettings().value("subtitleSize", 26))
        self.raised = False
        self.video.nativeSizeChanged.connect(lambda _s: self.relayout())

    def _text_item(self, top=False):
        item = QGraphicsTextItem()
        item.setDefaultTextColor(QColor("#FFDB73" if top else "white"))
        shadow = QGraphicsDropShadowEffect()
        shadow.setBlurRadius(12)
        shadow.setOffset(0, 1)
        shadow.setColor(QColor(0, 0, 0, 255))
        item.setGraphicsEffect(shadow)
        item.setZValue(2)
        self.scene_.addItem(item)
        return item

    def set_texts(self, main, second="", word=None):
        """`word` : place du mot en cours dans `main`, mis en couleur."""
        for item, text in ((self.subtitle, main), (self.second, second)):
            if not text:
                item.setHtml("")
                continue
            safe = _safe(text)
            if word and item is self.subtitle:
                a, b = word
                safe = f'{_safe(text[:a])}<span style="color:{theme.accent()}">{_safe(text[a:b])}</span>{_safe(text[b:])}'
            item.setHtml(f'<div align="center">{safe}</div>')
        self.relayout()

    def relayout(self):
        width, height = max(1, self.viewport().width()), max(1, self.viewport().height())
        self.scene_.setSceneRect(QRectF(0, 0, width, height))
        self.video.setSize(QSizeF(width, height))
        self.shade.setRect(0, 0, width, height)
        scale = max(0.6, min(1.7, height / 720))
        for item, ratio, top in ((self.subtitle, 1.0, False), (self.second, 0.85, True)):
            font = QFont("Segoe UI", max(9, int(self.size_points * ratio * scale)))
            font.setWeight(QFont.Weight.DemiBold)
            item.setFont(font)
            item.setTextWidth(width * 0.84)
            if top:
                item.setPos(width * 0.08, height * 0.10)
            else:
                # Les sous-titres remontent au-dessus des commandes quand elles sont affichées.
                bottom = height * (0.20 if self.raised else 0.07)
                item.setPos(width * 0.08, height - item.boundingRect().height() - bottom)

    def resizeEvent(self, event):
        super().resizeEvent(event)
        self.relayout()

    def mouseDoubleClickEvent(self, event):
        self.double_clicked.emit()

    def mouseReleaseEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            self.clicked.emit()
        super().mouseReleaseEvent(event)

    def mouseMoveEvent(self, event):
        self.moved.emit()
        super().mouseMoveEvent(event)


class _MiniWindow(QWidget):
    """Mini-lecteur flottant, toujours au premier plan, que l'on peut déplacer et redimensionner."""
    back = Signal()

    def __init__(self):
        super().__init__(None, Qt.WindowType.Window | Qt.WindowType.WindowStaysOnTopHint | Qt.WindowType.FramelessWindowHint)
        self.setWindowTitle("Cinevo")
        self.resize(480, 270)
        self.setStyleSheet("background:black;")
        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        self.video = QVideoWidget()
        layout.addWidget(self.video)
        self.close_button = _glyph_button("exitfull", L("Revenir au lecteur"), 14, 30, parent=self)
        self.close_button.clicked.connect(self.back.emit)
        self._drag = None

    def resizeEvent(self, event):
        self.close_button.move(self.width() - 36, 6)
        self.close_button.raise_()
        super().resizeEvent(event)

    def mousePressEvent(self, event):
        self._drag = event.globalPosition().toPoint() - self.frameGeometry().topLeft()

    def mouseMoveEvent(self, event):
        if self._drag is not None and event.buttons() & Qt.MouseButton.LeftButton:
            self.move(event.globalPosition().toPoint() - self._drag)

    def mouseReleaseEvent(self, event):
        self._drag = None

    def mouseDoubleClickEvent(self, event):
        self.back.emit()

    def wheelEvent(self, event):
        factor = 1.08 if event.angleDelta().y() > 0 else 0.92
        self.resize(int(self.width() * factor), int(self.width() * factor * 9 / 16))


class VideoPlayer(QWidget):
    closed = Signal()
    analysed = Signal(str)
    recalled = Signal(str, object)
    watched = Signal(dict, bool)                 # où on en est, et s'il faut prévenir tout de suite les autres appareils

    def __init__(self, parent=None):
        super().__init__(parent)
        # Pour lui seul : ses fenêtres (Séance à deux, TV) héritaient du noir, illisibles en thème clair.
        self.setAttribute(Qt.WidgetAttribute.WA_StyledBackground, True)
        self.setStyleSheet("VideoPlayer { background:black; }")
        self.files, self.index, self.cues, self.second_cues = [], 0, [], []
        self.subtitle_path, self.delay = None, 0.0
        self._word, self.word_follow = None, QSettings().value("subtitleWordFollow", False, type=bool)
        self.intro = None
        self.recap = None
        self._shown = self._shown2 = ""
        self._embedded_text = ""
        self.player = QMediaPlayer(self)
        self.audio = QAudioOutput(self)
        self.audio.setVolume(float(QSettings().value("videoVolume", 0.9)))
        self.player.setAudioOutput(self.audio)
        self.voiceover = voiceover.Voiceover(self, self.audio)
        from .flashguard import FlashGuard
        self.flashes = FlashGuard(self)
        self._flash_warned = False
        from .handsfree import HandsFree
        self.hands = HandsFree(self)
        self.hands.said.connect(self._obey)
        self.hands.changed.connect(lambda on: self.mic.setVisible(on))
        self.clear = None                            # « Voix claire », chargée au premier besoin
        self._muted = False
        self._voice_at = 0.0
        self.view = _VideoView()
        self.player.setVideoOutput(self.view.video)
        self.mini = None
        self.player.positionChanged.connect(self._position)
        self.player.durationChanged.connect(lambda ms: self.seek.setRange(0, ms))
        self.player.playbackStateChanged.connect(self._state)
        self.player.mediaStatusChanged.connect(self._status)
        self.player.errorOccurred.connect(lambda _e, text: self._flash(L("Lecture impossible : {error}", error=text)))
        try:
            self.player.videoSink().subtitleTextChanged.connect(self._embedded)
        except (AttributeError, RuntimeError):
            pass
        self.titles = {}
        self.engine = self.party = self.caster = None              # « Séance à deux » (moteur donné par l'application)
        # « Où en étais-je ? »
        self.elsewhere = lambda _path, _duration, _since, _done: None    # un autre appareil est-il allé plus loin ?
        self.last_seen = lambda _path: None          # dernière lecture d'après l'historique (donnée par l'application)
        self.recall_clips, self.recall_step, self.recall_offered = [], None, False
        self._recall_stop, self._recall_moving, self._opened_at = 0, False, None
        self.recalled.connect(self._offer_recall)
        self._recall_timer = QTimer(self)
        self._recall_timer.setSingleShot(True)
        self._recall_timer.setInterval(20_000)
        self._recall_timer.timeout.connect(self._hide_recall)
        self.analysed.connect(lambda _p: self._refresh_skip(self.player.position()))

        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.addWidget(self.view)
        self._build_overlays()
        self._shortcuts()
        self.view.double_clicked.connect(self.toggle_fullscreen)
        self.view.clicked.connect(self._click)
        self.view.moved.connect(self.show_controls)
        self._hide_timer = QTimer(self)
        self._hide_timer.setSingleShot(True)
        self._hide_timer.setInterval(3000)
        self._hide_timer.timeout.connect(self._auto_hide)
        self._click_timer = QTimer(self)
        self._click_timer.setSingleShot(True)
        self._click_timer.setInterval(230)
        self._click_timer.timeout.connect(self.toggle)
        self._save_timer = QTimer(self)
        self._save_timer.setInterval(5000)
        self._save_timer.timeout.connect(lambda: self._save_position())
        self._countdown = None

    # -- construction -----------------------------------------------------

    def _build_overlays(self):
        host = self.view.viewport()
        self.top = _Overlay(True, host)
        top = QHBoxLayout(self.top)
        top.setContentsMargins(14, 10, 14, 26)
        back = _glyph_button("back", L("Fermer"), 18)
        back.clicked.connect(self.close_player)
        titles = QVBoxLayout()
        self.title = QLabel("")
        self.title.setStyleSheet("color:white; font-size:17px; font-weight:600; background:transparent;")
        self.subtitle_line = QLabel("")
        self.subtitle_line.setStyleSheet("color:rgba(255,255,255,0.75); font-size:13px; background:transparent;")
        titles.addWidget(self.title)
        titles.addWidget(self.subtitle_line)
        top.addWidget(back)
        top.addLayout(titles, 1)
        self.speed_button = _glyph_button("speed", L("Vitesse de lecture"))
        self.audio_button = _glyph_button("music", L("Piste audio"))
        self.cc = _glyph_button("cc", L("Sous-titres"))
        self.shot_button = _glyph_button("\uE722", L("Enregistrer l'image affichée"))
        self.party_button = _glyph_button("\uE716", L("Séance à deux"))
        self.party_button.clicked.connect(self._party)
        self.cast_button = _glyph_button("\uE7F4", L("Regarder sur la TV"))
        self.cast_button.clicked.connect(self._cast)
        self.mini_button = _glyph_button("\uE944", L("Mini-lecteur flottant"))
        self.speed_button.clicked.connect(self._speed_menu)
        self.audio_button.clicked.connect(self._audio_menu)
        self.cc.clicked.connect(self._subtitle_menu)
        self.shot_button.clicked.connect(self._screenshot)
        self.mini_button.clicked.connect(self.open_mini)
        for button in (self.speed_button, self.audio_button, self.cc, self.shot_button, self.party_button, self.cast_button, self.mini_button):
            top.addWidget(button)

        self.center = QWidget(host)
        self.center.setStyleSheet("background:transparent;")
        center = QHBoxLayout(self.center)
        center.setSpacing(16)
        self.prev_button = _glyph_button("prev", L("Vidéo précédente"), 24, 72)
        self.back10 = _glyph_button("\uED3C", L("Reculer de 10 s"), 26, 72)
        self.play_button = _glyph_button("pause", L("Lecture / pause"), 34, 84)
        self.play_button.setStyleSheet(self.play_button.styleSheet().replace("rgba(255,255,255,0.0)", "rgba(0,0,0,0.45)"))
        self.fwd10 = _glyph_button("\uED3D", L("Avancer de 10 s"), 26, 72)
        self.next_button = _glyph_button("next", L("Vidéo suivante"), 24, 72)
        for button in (self.prev_button, self.back10, self.play_button, self.fwd10, self.next_button):
            center.addWidget(button)
        self.prev_button.clicked.connect(self.previous)
        self.back10.clicked.connect(lambda: self.skip(-10))
        self.play_button.clicked.connect(self.toggle)
        self.fwd10.clicked.connect(lambda: self.skip(10))
        self.next_button.clicked.connect(self.next)

        self.bottom = _Overlay(False, host)
        bottom = QVBoxLayout(self.bottom)
        bottom.setContentsMargins(18, 30, 18, 12)
        row = QHBoxLayout()
        self.elapsed = QLabel("0:00")
        self.remaining = QLabel("0:00")
        for label in (self.elapsed, self.remaining):
            label.setStyleSheet("color:white; background:transparent; font-size:13px;")
        self.seek = _Seek()
        self.seek.sliderMoved.connect(self._go)
        self.seek.hovered.connect(lambda value, point: QToolTip.showText(point - QPoint(0, 46), clock(value / 1000), self.seek))
        row.addWidget(self.elapsed)
        row.addWidget(self.seek, 1)
        row.addWidget(self.remaining)
        bottom.addLayout(row)
        tools = QHBoxLayout()
        self.mute_button = _glyph_button("volume", L("Son"), 18, 38)
        self.mute_button.clicked.connect(self._toggle_mute)
        self.volume = QSlider(Qt.Orientation.Horizontal)
        self.volume.setRange(0, 100)
        self.volume.setFixedWidth(120)
        self.volume.setValue(int(self.audio.volume() * 100))
        self.volume.valueChanged.connect(self._volume)
        self.speed_label = QLabel("")
        self.speed_label.setStyleSheet("color:white; background:transparent;")
        self.full_button = _glyph_button("full", L("Plein écran"), 18, 38)
        self.full_button.clicked.connect(self.toggle_fullscreen)
        tools.addWidget(self.mute_button)
        tools.addWidget(self.volume)
        tools.addStretch(1)
        tools.addWidget(self.speed_label)
        tools.addWidget(self.full_button)
        bottom.addLayout(tools)

        # « Passer l'intro » / « Passer le récapitulatif » / « Épisode suivant », en bas à droite.
        self.skip_button = QPushButton("", host)
        self.skip_button.setCursor(Qt.CursorShape.PointingHandCursor)
        self.skip_button.setStyleSheet("""
            QPushButton { background: rgba(20,20,20,0.82); color: white; border: 1px solid rgba(255,255,255,0.65);
                          border-radius: 10px; padding: 11px 20px; font-size: 15px; font-weight: 600; }
            QPushButton:hover { background: white; color: black; }""")
        self.skip_button.hide()
        self.skip_button.clicked.connect(self._skip_clicked)
        self._skip_target = None
        # Toujours visible quand le micro écoute, même commandes cachées ; un clic coupe le micro.
        self.mic = QPushButton("", host)
        self.mic.setStyleSheet("background: rgba(239,68,68,0.78); color:white; border:none; border-radius:13px; padding:5px 12px; font-weight:600;")
        self.mic.setCursor(Qt.CursorShape.PointingHandCursor)
        self.mic.setToolTip(L("Couper le micro"))
        self.mic.clicked.connect(lambda: self.hands.stop())
        self.mic.hide()
        self.flash = QLabel("", host)
        self.flash.setStyleSheet("background: rgba(0,0,0,0.7); color: white; border-radius: 12px; padding: 10px 16px; font-size:15px;")
        self.flash.hide()
        self._flash_timer = QTimer(self)
        self._flash_timer.setSingleShot(True)
        self._flash_timer.timeout.connect(self.flash.hide)
        host.installEventFilter(self)

    def eventFilter(self, obj, event):
        if obj is self.view.viewport() and event.type() == QEvent.Type.Resize:
            self._place()
        return super().eventFilter(obj, event)

    def _place(self):
        host = self.view.viewport()
        w, h = host.width(), host.height()
        self.top.setGeometry(0, 0, w, 86)
        self.bottom.setGeometry(0, h - 112, w, 112)
        self.center.adjustSize()
        self.center.move((w - self.center.width()) // 2, (h - self.center.height()) // 2)
        self.skip_button.adjustSize()
        self.skip_button.move(w - self.skip_button.width() - 28, h - 112 - self.skip_button.height() - 12)
        self.mic.adjustSize()
        self.mic.move(24, 96)
        self.flash.adjustSize()
        self.flash.move((w - self.flash.width()) // 2, 96)

    def _shortcuts(self):
        keys = ((Qt.Key.Key_Space, self.toggle), (Qt.Key.Key_K, self.toggle),
                (Qt.Key.Key_Left, lambda: self.skip(-10)), (Qt.Key.Key_Right, lambda: self.skip(10)),
                (Qt.Key.Key_J, lambda: self.skip(-10)), (Qt.Key.Key_L, lambda: self.skip(10)),
                (Qt.Key.Key_Up, lambda: self.volume.setValue(self.volume.value() + 5)),
                (Qt.Key.Key_Down, lambda: self.volume.setValue(self.volume.value() - 5)),
                (Qt.Key.Key_F, self.toggle_fullscreen), (Qt.Key.Key_M, self._toggle_mute),
                (Qt.Key.Key_N, self.next), (Qt.Key.Key_P, self.previous), (Qt.Key.Key_S, self._skip_clicked),
                (Qt.Key.Key_Escape, self._escape))
        for key, action in keys:
            shortcut = QShortcut(QKeySequence(key), self)
            shortcut.setContext(Qt.ShortcutContext.WidgetWithChildrenShortcut)
            shortcut.activated.connect(action)

    # -- affichage des commandes -------------------------------------------

    def show_controls(self):
        for widget in (self.top, self.bottom, self.center):
            widget.show()
        self.party_button.setVisible(self.engine is not None and not self._online(self.current()) and QSettings().value("watchParty", True, type=bool))
        self.view.raised = True
        self.view.relayout()
        self.view.viewport().unsetCursor()
        self._hide_timer.start()

    def _auto_hide(self):
        if self.player.playbackState() != QMediaPlayer.PlaybackState.PlayingState:
            return
        for widget in (self.top, self.bottom, self.center):
            widget.hide()
        self.view.raised = False
        self.view.relayout()
        self.view.viewport().setCursor(Qt.CursorShape.BlankCursor)

    def _flash(self, text, seconds=2.2):
        self.flash.setText(text)
        self._place()
        self.flash.show()
        self.flash.raise_()
        self._flash_timer.start(int(seconds * 1000))

    def _click(self):
        # Un clic : lecture / pause (après un court délai, pour laisser place au double-clic).
        self._click_timer.start()

    def _escape(self):
        if self.window().isFullScreen():
            self.toggle_fullscreen()
        else:
            self.close_player()

    # -- lecture ------------------------------------------------------------

    def open_streams(self, streams, index=0):
        """Vidéos en ligne : [(adresse, titre)]."""
        self.titles = dict(streams)
        self.open_files([url for url, _title in streams], index)

    @staticmethod
    def _online(path):
        return path.startswith(("http://", "https://"))

    pending_start = None
    second_path = None

    def open_files(self, files, index=0):
        self.files = [f for f in files if f]
        if self.files:
            self.play_index(max(0, min(index, len(self.files) - 1)))
            self.setFocus()

    def current(self):
        return self.files[self.index] if self.files else ""

    def play_index(self, index):
        self._save_position()
        self._reset_recall()
        self.voiceover.stop()
        self._countdown = None
        self.index = index
        path = self.files[index]
        online = self._online(path)
        name = self.titles.get(path) or os.path.splitext(os.path.basename(path))[0]
        info = None if online else series.parse(path)
        self.title.setText(name if not info else info[0])
        if info:
            self.subtitle_line.setText(L("Saison {s} · Épisode {e}", s=info[1], e=info[2]))
        else:
            self.subtitle_line.setText(L("{index} sur {count}", index=index + 1, count=len(self.files)) if len(self.files) > 1 else "")
        # Jamais désactivés : un bouton qui ne répond pas laisse croire que le clic n'est pas passé.
        self.prev_button.setVisible(len(self.files) > 1)
        self.next_button.setVisible(len(self.files) > 1)
        self.second_cues = []
        self.second_path = None
        found = [] if online else subtitles.find(path)
        self.subtitle_path = found[0] if found and QSettings().value("autoSubtitles", True, type=bool) else None
        self.cues = subtitles.load(self.subtitle_path) if self.subtitle_path else []
        self.delay = float(QSettings().value("subdelay/" + path, 0.0))
        self._shown = self._shown2 = ""
        self.view.set_texts("")
        self.intro = self._stored("intro/" + path)
        recap_end = QSettings().value("recap/" + path, None)
        self.recap = (0.0, float(recap_end)) if recap_end not in (None, "", "0", 0) and float(recap_end) > 3 else None
        self.seek.marks = []
        self.player.setSource(QUrl.fromEncoded(path.encode()) if online else QUrl.fromLocalFile(path))
        saved = int(QSettings().value("pos/" + path, 0))
        asked, self.pending_start = self.pending_start, None      # « Ma TV » : (chemin, ms), en direct ou depuis le début
        live = asked[1] if asked and asked[0] == path else None
        self._resume_at = live or None if live is not None else saved - 1500 if saved > 10_000 and QSettings().value("resumeVideo", True, type=bool) else None
        self.player.setPlaybackRate(float(QSettings().value("videoSpeed", 1.0)))
        self._update_speed_label()
        self._apply_clear_voice()
        self.player.play()
        self.flashes.stop()
        self._flash_warned = False
        if not online and self.flashes.on():
            # L'image d'abord : l'examen commence deux secondes après.
            QTimer.singleShot(2000, self, lambda: path == self.current() and self.flashes.start(path, self.player.position() / 1000))
        if self._resume_at and not online and live is None:
            self._prepare_recall(path, saved, found)
        self._save_timer.start()
        self._listen()
        self.show_controls()
        self._analyse_opening(path)

    def _cast(self):
        if self.caster is None:
            from .castdialog import CastDialog
            self.caster = CastDialog(self, self.engine)
        self.caster.show()
        self.caster.raise_()

    def _party(self):
        if self.party is None:
            from .party import PartyDialog
            self.party = PartyDialog(self, self.engine)
        self.party.show()
        self.party.raise_()

    # -- reprise partout -------------------------------------------------------

    @staticmethod
    def _language(value):
        name = getattr(value, "name", "")
        return QLocale.languageToCode(value) if name and name not in ("AnyLanguage", "C") else ""

    def _tell(self, position, now):
        path = self.current()
        if not path or self._online(path):
            return
        track = self.player.activeAudioTrack()
        tracks = self.player.audioTracks()
        audio = self._language(tracks[track].value(QMediaMetaData.Key.Language)) if 0 <= track < len(tracks) else ""
        shown = voiceover.language_of(self.cues, self.subtitle_path) if self.cues else ""
        self.watched.emit({"path": path, "position": position / 1000, "duration": self.player.duration() / 1000, "audio": audio,
                           "subtitles": (shown or "") if self.cues or self.player.activeSubtitleTrack() >= 0 else "off"}, now)

    def _look_elsewhere(self):
        path = self.current()
        if not path or self._online(path):
            return
        place = self._opened_at or 0
        since = float(QSettings().value("posDate/" + path, 0) or 0) or self.last_seen(path) or 0

        def found(mark):
            # On n'interrompt pas quelqu'un qui a déjà avancé, ou qui regarde le rappel.
            now = self.player.position()
            if not mark or path != self.current() or self.recall_step is not None or abs(now - place) > 10_000:
                return
            target = int(mark["position"] * 1000)
            if abs(target - now) > 5000:
                self._reset_recall()
                self.player.setPosition(target if target > 10_000 else 0)
                if target > 10_000:
                    self._flash(L("Repris depuis « {name} » à {time}", name=mark["name"], time=clock(target / 1000)), 3.5)
            self._use_languages(mark)
        self.elsewhere(path, self.player.duration() / 1000, since, found)

    def _use_languages(self, mark):
        for index, track in enumerate(self.player.audioTracks()):
            code = self._language(track.value(QMediaMetaData.Key.Language))
            if code and code[:2] == mark["audio"][:2] and index != self.player.activeAudioTrack():
                self.player.setActiveAudioTrack(index)
                break
        wanted = mark["subtitles"]
        if wanted == "off":
            self._choose_subtitle(None)
            self.player.setActiveSubtitleTrack(-1)
        elif wanted:
            for path in subtitles.find(self.current()):
                parts = os.path.basename(path).lower().split(".")
                if any(len(part) in (2, 3) and part[:2] == wanted[:2] for part in parts[1:-1]) and path != self.subtitle_path:
                    self._choose_subtitle(path)
                    break

    # -- « Où en étais-je ? » ------------------------------------------------

    def _go(self, ms):
        """Va ailleurs parce qu'on l'a demandé : un rappel en cours s'arrête là."""
        if self.recall_step is not None:
            self._reset_recall()
        self.player.setPosition(max(0, int(ms)))
        if self.clear is not None and self.clear.active:
            self.clear.flush()

    def _reset_recall(self):
        self._recall_timer.stop()
        self.recall_clips, self.recall_step, self.recall_offered = [], None, False
        self._recall_moving, self._opened_at = False, None

    def _prepare_recall(self, path, stop, found):
        self._opened_at = stop
        known = float(QSettings().value("posDate/" + path, 0) or 0) or self.last_seen(path)
        if not QSettings().value("recallOffer", True, type=bool) or not recall.due(known, time.time()):
            return
        delay = self.delay

        def work():
            cues = subtitles.load(found[0]) if found else []
            lines = [(a + delay, b + delay, recall.spoken(text)) for a, b, text in cues]
            try:
                self.recalled.emit(path, (stop, recall.plan(stop / 1000, lines)))
            except RuntimeError:                     # lecteur fermé entre-temps
                pass
        threading.Thread(target=work, daemon=True).start()

    def _offer_recall(self, path, result):
        stop, clips = result
        if path != self.current() or self._opened_at != stop or not clips:
            return
        self.recall_clips, self._recall_stop, self.recall_offered = clips, stop, True
        self._recall_timer.start()
        self._refresh_skip(self.player.position())

    def _hide_recall(self):
        self.recall_offered = False
        self._refresh_skip(self.player.position())

    def _start_recall(self):
        self._recall_timer.stop()
        self.recall_offered = False
        self._show_recall(0)
        self.player.play()

    def _show_recall(self, step):
        self.recall_step, self._recall_moving = step, True
        self.player.setPosition(int(self.recall_clips[step][0] * 1000))

    def _end_recall(self):
        """Fin du rappel, ou « Passer le rappel » : retour à l'endroit de l'arrêt."""
        self.recall_step = None
        self.player.setPosition(self._recall_stop)
        self._flash(L("Vous en étiez ici."))

    def _follow_recall(self, ms):
        if self.recall_step is None:
            return
        start, end = self.recall_clips[self.recall_step]
        if self._recall_moving:                      # les positions d'avant le saut ne comptent pas
            self._recall_moving = not start * 1000 - 1500 <= ms < end * 1000
        elif ms >= end * 1000:
            self._move_recall(self.recall_step + 1)

    def _move_recall(self, step):
        if step < len(self.recall_clips):
            self._show_recall(step)
        else:
            self._end_recall()

    def _stored(self, key):
        value = QSettings().value(key, None)
        if isinstance(value, (list, tuple)) and len(value) == 2:
            return float(value[0]), float(value[1])
        if isinstance(value, str) and "|" in value:
            a, b = value.split("|", 1)
            return float(a), float(b)
        return None

    def _analyse_opening(self, path):
        """En arrière-plan : générique (comparé aux épisodes voisins) puis récapitulatif."""
        from . import ffmpeg
        if self._online(path) or not ffmpeg.available() or not series.parse(path):
            return
        neighbours = series.neighbours(path, self.files)
        if not neighbours:
            return
        need_intro = self.intro is None and not QSettings().value("introTried/" + path, False, type=bool)
        need_recap = QSettings().value("recap/" + path, None) is None
        previous = None
        ordered = sorted(self.files, key=lambda f: (series.parse(f) or ("", 0, 0))[1:])
        if path in ordered and ordered.index(path) > 0:
            previous = ordered[ordered.index(path) - 1]

        def work():
            from . import soundprint
            settings = QSettings()
            intro = self.intro
            if need_intro:
                settings.setValue("introTried/" + path, True)
                for other in neighbours:
                    try:
                        found = soundprint.common_intro(path, other)
                    except Exception:  # noqa: BLE001
                        found = None
                    if found:
                        intro = found
                        settings.setValue("intro/" + path, f"{found[0]}|{found[1]}")
                        break
            if need_recap and intro and previous and intro[0] >= 15:
                try:
                    recap = soundprint.is_recap(path, intro[0], previous)
                except Exception:  # noqa: BLE001
                    recap = None
                if recap is not None:
                    settings.setValue("recap/" + path, intro[0] if recap else 0)
            if path == self.current():
                self.intro = intro
                recap_end = settings.value("recap/" + path, None)
                self.recap = (0.0, float(recap_end)) if recap_end not in (None, "", "0", 0) and float(recap_end) > 3 else None
                self.analysed.emit(path)
        threading.Thread(target=work, daemon=True).start()

    def _status(self, status):
        if status == QMediaPlayer.MediaStatus.LoadedMedia and getattr(self, "_resume_at", None):
            self.player.setPosition(self._resume_at)
            self._flash(L("Reprise à {time}", time=clock(self._resume_at / 1000)))
            self._resume_at = None
            self._look_elsewhere()
        elif status == QMediaPlayer.MediaStatus.LoadedMedia:
            self._look_elsewhere()
        elif status == QMediaPlayer.MediaStatus.EndOfMedia:
            QSettings().remove("pos/" + self.current())
            self._tell(0, True)
            if self.index < len(self.files) - 1 and QSettings().value("autoNextVideo", True, type=bool):
                self.play_index(self.index + 1)

    def toggle(self):
        if self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState:
            self.player.pause()
        else:
            self.player.play()
        self.show_controls()

    def skip(self, seconds):
        if self.recall_step is not None:             # ±10 s change de passage : l'endroit de l'arrêt n'est pas perdu
            self._move_recall(self.recall_step + (seconds > 0))
            self.show_controls()
            return
        self._go(self.player.position() + int(seconds * 1000))
        self._flash(("+" if seconds > 0 else "−") + f"{abs(seconds)} s", 0.8)
        self.show_controls()

    def next(self):
        if self.index < len(self.files) - 1:
            self.play_index(self.index + 1)
            self._tell_video()
        else:
            self._flash(L("C'est la dernière vidéo de la liste."))
        self.show_controls()

    def previous(self):
        """Toujours la vidéo d'avant, là où elle s'était arrêtée ; la première revient au début."""
        if self.index > 0:
            self.play_index(self.index - 1)
            self._tell_video()
        else:
            self._go(0)
            self._flash(L("C'est la première vidéo : retour au début."))
        self.show_controls()

    def _tell_video(self):
        place = L("{index} sur {count}", index=self.index + 1, count=len(self.files))
        self._flash(f"{place} · {self.title.text()}")

    def close_player(self):
        self.voiceover.stop()
        self.flashes.stop()
        self.hands.stop()
        if self.caster is not None:
            self.caster.stop()
            self.caster.hide()
        if self.party is not None:
            self.party.leave()
            self.party.hide()
        self.close_mini(resume=False)
        self._save_position(leaving=True)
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
            if hasattr(window, "set_sidebar_visible"):
                window.set_sidebar_visible(True)
        else:
            if hasattr(window, "set_sidebar_visible"):
                window.set_sidebar_visible(False)
            window.showFullScreen()
            self.full_button.setText(theme.ICON["exitfull"])
        self.show_controls()

    def _save_position(self, leaving=False):
        """`leaving` : pause ou fermeture (les autres appareils sont prévenus tout de suite)."""
        path = self.current()
        if not path:
            return
        position, duration = self.player.position(), self.player.duration()
        if self.recall_step is not None:             # pendant le rappel, l'endroit de l'arrêt ne bouge pas
            position = self._recall_stop
        if duration > 60_000 and 10_000 < position < duration - 20_000:
            QSettings().setValue("pos/" + path, position)
            QSettings().setValue("posDuration/" + path, duration)
            # La date ne change qu'après 30 s de film : ouvrir puis refermer ne compte pas comme regarder.
            if self._opened_at is None or abs(position - self._opened_at) >= 30_000:
                self._opened_at = None
                QSettings().setValue("posDate/" + path, time.time())
                self._tell(position, leaving)

    # -- mini-lecteur ---------------------------------------------------------

    def open_mini(self):
        if self.mini is None:
            self.mini = _MiniWindow()
            self.mini.back.connect(lambda: self.close_mini(resume=True))
        self.player.setVideoOutput(self.mini.video)
        self.mini.show()
        self.mini.raise_()
        self.window().showMinimized()

    def close_mini(self, resume=True):
        if self.mini is None or not self.mini.isVisible():
            return
        self.player.setVideoOutput(self.view.video)
        self.mini.hide()
        if resume:
            self.window().showNormal()
            self.window().activateWindow()

    # -- suivi ------------------------------------------------------------------

    def _listen(self):
        if not self.hands.on():
            self.hands.stop()
            return
        from .handsfree import language
        from faxel.core import orders
        self.mic.setText("🎙 « " + orders.phrases(language())[0].split()[0] + "… »")
        if not self.hands.start():
            self._flash(L("Mains libres : aucun micro trouvé.") if self.hands.problem == "micro" else
                        L("Mains libres : ajoutez la reconnaissance vocale de votre langue dans Windows (Paramètres › Heure et langue › Voix)."), 5)
        self._place()

    def _obey(self, order, text):
        {"pause": self.player.pause, "play": self.player.play, "forward": lambda: self.skip(10), "back": lambda: self.skip(-10), "next": self.next,
         "louder": lambda: self.volume.setValue(self.volume.value() + 15), "quieter": lambda: self.volume.setValue(self.volume.value() - 15)}[order]()
        self._flash("🎙 " + text, 1.5)

    def _shade(self, seconds):
        """Image assombrie pendant un passage qui clignote, et avertissement au premier trouvé."""
        flashing = self.flashes.flashing(seconds)
        self.view.shade.setVisible(flashing)
        if self.flashes.spans and not self._flash_warned:
            self._flash_warned = True
            self._flash(L("Flashs dans cette vidéo : image assombrie."), 6)

    def _position(self, ms):
        self._shade(ms / 1000)
        self._follow_recall(ms)
        if not self.seek.isSliderDown():
            self.seek.setValue(ms)
        self.elapsed.setText(clock(ms / 1000))
        self.remaining.setText("−" + clock((self.player.duration() - ms) / 1000))
        self._refresh_subtitles(ms / 1000)
        self._refresh_skip(ms)

    def _refresh_skip(self, ms):
        now = ms / 1000
        duration = self.player.duration() / 1000
        label, target = None, None
        if self.recall_step is not None:
            label, target = L("Passer le rappel ({n} sur {total})", n=self.recall_step + 1, total=len(self.recall_clips)), -2
        elif self.recall_offered:
            label, target = L("Où en étais-je ? Rappel de {n} s", n=int(recall.CLIP) * len(self.recall_clips)), -3
        elif self.recap and max(1, self.recap[0]) <= now < self.recap[1] - 1:
            label, target = L("Passer le récapitulatif"), self.recap[1]
        elif self.intro and self.intro[0] <= now < self.intro[1] - 1:
            label, target = L("Passer l'intro"), self.intro[1]
        elif series.parse(self.current()) and self.index < len(self.files) - 1 and duration > 120 and duration - now < 25:
            label, target = L("Épisode suivant ({n})", n=int(duration - now)), -1
        if label:
            if self.skip_button.text() != label:
                self.skip_button.setText(label)
                self._place()
            self._skip_target = target
            self.skip_button.show()
            self.skip_button.raise_()
        else:
            self.skip_button.hide()
            self._skip_target = None

    def _skip_clicked(self):
        if self._skip_target is None:
            return
        self.skip_button.hide()
        if self._skip_target == -1:
            self.next()
        elif self._skip_target == -2:
            self._end_recall()
        elif self._skip_target == -3:
            self._start_recall()
        else:
            self.player.setPosition(int(self._skip_target * 1000))

    def _state(self, state):
        playing = state == QMediaPlayer.PlaybackState.PlayingState
        self.play_button.setText(theme.ICON["pause" if playing else "play"])
        if not playing:
            if state == QMediaPlayer.PlaybackState.PausedState:
                self._save_position(leaving=True)
            self.voiceover.hush()
            self.show_controls()
            self._hide_timer.stop()
        else:
            self._hide_timer.start()

    def _embedded(self, text):
        self._embedded_text = text or ""
        if not self.cues:
            self.view.set_texts(self._embedded_text)

    def _refresh_subtitles(self, seconds):
        if not self.cues and not self.second_cues:
            return
        at = seconds - self.delay
        if self.voiceover.active:
            if abs(at - self._voice_at) > 1.5 or self.player.playbackState() != QMediaPlayer.PlaybackState.PlayingState:
                self.voiceover.hush()
            else:
                self.voiceover.follow(subtitles.cue_at(self.cues, at), at)
            self._voice_at = at
        main = subtitles.text_at(self.cues, at) if self.cues else self._embedded_text
        second = subtitles.text_at(self.second_cues, at) if self.second_cues else ""
        if second == main:
            second = ""
        word = None
        if main and self.word_follow and self.cues:
            cue = subtitles.cue_at(self.cues, at)
            word = subtitles.spoken(main, cue[0], cue[1], at) if cue and cue[2] == main else None
        if main != self._shown or second != self._shown2 or word != self._word:
            if self._shown and not main and self.recall_step is None and QSettings().value("pauseAfterCue", False, type=bool) \
                    and self.player.playbackState() == QMediaPlayer.PlaybackState.PlayingState:
                self.player.pause()
            self._shown, self._shown2, self._word = main, second, word
            self.view.set_texts(main, second, word)

    def _volume(self, value):
        self.audio.setVolume(value / 100)
        self._mute(False)
        self.mute_button.setText(theme.ICON["volume" if value else "mute"])
        QSettings().setValue("videoVolume", value / 100)

    def _toggle_mute(self):
        self._mute(not self._muted)
        self.mute_button.setText(theme.ICON["mute" if self._muted else "volume"])
        self._flash(L("Son coupé") if self._muted else L("Son rétabli"), 0.9)

    def _mute(self, on):
        self._muted = on
        if self.clear is not None and self.clear.active:
            self.clear.volume(0 if on else self.audio.volume())
        else:
            self.audio.setMuted(on)

    def _update_speed_label(self):
        rate = self.player.playbackRate()
        self.speed_label.setText("" if abs(rate - 1) < 0.01 else f"{rate:g}×".replace(".", ","))

    # -- menus --------------------------------------------------------------------

    def _menu(self):
        menu = QMenu(self)
        menu.setStyleSheet("QMenu { background:#1c1d22; color:white; border:1px solid #333; border-radius:10px; padding:6px; }"
                           "QMenu::item { padding:7px 22px; border-radius:6px; } QMenu::item:selected { background:#33343a; }")
        return menu

    def _show_menu(self, menu, button):
        menu.exec(button.mapToGlobal(button.rect().bottomLeft()))

    def _speed_menu(self):
        menu = self._menu()
        for value in SPEEDS:
            mark = "✓ " if abs(self.player.playbackRate() - value) < 0.01 else "   "
            menu.addAction(mark + f"{value:g}×".replace(".", ",")).triggered.connect(lambda _c=False, v=value: self._set_speed(v))
        self._show_menu(menu, self.speed_button)

    def _set_speed(self, value):
        self.player.setPlaybackRate(value)
        QSettings().setValue("videoSpeed", value)
        self._apply_clear_voice()
        self._update_speed_label()
        self._flash(f"{value:g}×".replace(".", ","), 0.9)

    def _audio_menu(self):
        menu = self._menu()
        tracks = self.player.audioTracks()
        if not tracks:
            menu.addAction(L("Une seule piste audio")).setEnabled(False)
        for i, track in enumerate(tracks):
            language = track.value(QMediaMetaData.Key.Language)
            title = track.value(QMediaMetaData.Key.Title)
            name = title or (language.name if hasattr(language, "name") else "") or L("Piste {n}", n=i + 1)
            mark = "✓ " if i == self.player.activeAudioTrack() else "   "
            menu.addAction(mark + str(name)).triggered.connect(lambda _c=False, n=i: self.player.setActiveAudioTrack(n))
        menu.addSeparator()
        clear = QAction(L("Voix claire"), menu)
        clear.setCheckable(True)
        clear.setChecked(QSettings().value("clearVoice", False, type=bool))
        clear.toggled.connect(self._clear_voice)
        menu.addAction(clear)
        self._show_menu(menu, self.audio_button)

    def _clear_voice(self, on):
        QSettings().setValue("clearVoice", on)
        self._apply_clear_voice()
        if on and not (self.clear and self.clear.active):
            self._flash(L("Voix claire marche à la vitesse normale, sans doublage."))
        else:
            self._flash(L("Voix claire") if on else L("Son d'origine"))

    def _apply_clear_voice(self):
        """Seulement à la vitesse normale et sans doublage ; sinon le son d'origine joue comme d'habitude."""
        wanted = (QSettings().value("clearVoice", False, type=bool) and bool(self.current()) and not self.voiceover.active
                  and abs(self.player.playbackRate() - 1) < 0.01)
        if self.clear is None:
            if not wanted:
                return
            from .voiceclear import ClearVoice
            self.clear = ClearVoice(self.player, self.audio)
        self.clear.set(wanted)
        if self.clear.active:
            self.clear.volume(0 if self._muted else self.audio.volume())
        elif not self.voiceover.active:
            self.audio.setMuted(self._muted)

    def _subtitle_menu(self):
        menu = self._menu()
        path = self.current()
        menu.addAction(("✓ " if not self.cues and self.player.activeSubtitleTrack() < 0 else "   ") + L("Désactivés")).triggered.connect(
            lambda: (self._choose_subtitle(None), self.player.setActiveSubtitleTrack(-1)))
        for found in subtitles.find(path):
            menu.addAction(("✓ " if found == self.subtitle_path else "   ") + os.path.basename(found)).triggered.connect(
                lambda _c=False, f=found: self._choose_subtitle(f))
        for i, track in enumerate(self.player.subtitleTracks()):
            language = track.value(QMediaMetaData.Key.Language)
            name = track.value(QMediaMetaData.Key.Title) or (language.name if hasattr(language, "name") else "") or L("Piste {n}", n=i + 1)
            mark = "✓ " if i == self.player.activeSubtitleTrack() and not self.cues else "   "
            menu.addAction(mark + L("Intégrés : {name}", name=name)).triggered.connect(
                lambda _c=False, n=i: (self._choose_subtitle(None), self.player.setActiveSubtitleTrack(n)))
        menu.addAction("   " + L("Ouvrir un fichier de sous-titres…")).triggered.connect(self._pick_subtitle)
        menu.addSeparator()
        second = menu.addMenu(L("Deuxième langue"))
        second.addAction(L("Aucune")).triggered.connect(lambda: self._choose_second(None))
        for found in subtitles.find(path):
            second.addAction(os.path.basename(found)).triggered.connect(lambda _c=False, f=found: self._choose_second(f))
        delay = menu.addMenu(L("Décalage : {value} s", value=f"{self.delay:+.1f}".replace(".", ",")))
        for step in (-1.0, -0.5, -0.1, 0.1, 0.5, 1.0):
            delay.addAction(f"{step:+.1f} s".replace(".", ",")).triggered.connect(lambda _c=False, s=step: self._shift(s))
        delay.addAction(L("Remettre à zéro")).triggered.connect(lambda: self._shift(None))
        dub = QAction(L("Doublage : lire à voix haute"), menu)
        dub.setCheckable(True)
        dub.setChecked(self.voiceover.active)
        dub.setEnabled(bool(self.cues))
        dub.toggled.connect(self._dub)
        menu.addAction(dub)
        menu.addAction(L("Synchroniser automatiquement")).triggered.connect(self._auto_sync)
        size = menu.addMenu(L("Taille du texte"))
        for points in (18, 22, 26, 32, 40, 48):
            size.addAction(("✓ " if points == self.view.size_points else "   ") + str(points)).triggered.connect(
                lambda _c=False, p=points: self._set_size(p))
        follow = QAction(L("Mot à mot"), menu)
        follow.setCheckable(True)
        follow.setChecked(self.word_follow)
        follow.toggled.connect(self._follow_words)
        menu.addAction(follow)
        learn = QAction(L("Pause après chaque réplique"), menu)
        learn.setCheckable(True)
        learn.setChecked(QSettings().value("pauseAfterCue", False, type=bool))
        learn.toggled.connect(lambda on: QSettings().setValue("pauseAfterCue", on))
        menu.addAction(learn)
        if series.parse(path):
            menu.addSeparator()
            menu.addAction(L("L'intro commence ici")).triggered.connect(self._mark_intro_start)
            menu.addAction(L("L'intro se termine ici")).triggered.connect(self._mark_intro_end)
            menu.addAction(L("Le récapitulatif se termine ici")).triggered.connect(self._mark_recap)
        self._show_menu(menu, self.cc)

    def _follow_words(self, on):
        self.word_follow = on
        QSettings().setValue("subtitleWordFollow", on)
        self._refresh_subtitles(self.player.position() / 1000)

    def _dub(self, on):
        if not on:
            self.voiceover.stop()
            self._apply_clear_voice()
            self._flash(L("Voix d'origine"))
            return
        if self.clear is not None:
            self.clear.set(False)
        language = voiceover.language_of(self.cues, self.subtitle_path)
        if not language:
            self._flash(L("Langue des sous-titres non reconnue."))
        elif self.voiceover.start(language):
            self._voice_at = self.player.position() / 1000 - self.delay
            self._flash(L("Doublage actif : {langue}", langue=voiceover.name(language)))
        else:
            self._flash(L("Aucune voix « {langue} » sur ce PC. Ajoutez-la dans Windows : Paramètres › Heure et langue › Voix.", langue=voiceover.name(language)))

    def _choose_subtitle(self, path):
        again = self.voiceover.active
        self.voiceover.stop()
        self.subtitle_path = path
        self.cues = subtitles.load(path) if path else []
        self._shown = None
        self.view.set_texts("")
        self._refresh_subtitles(self.player.position() / 1000)
        if again and self.cues:             # doublage en cours : il suit la langue des nouveaux sous-titres
            self._dub(True)

    def _choose_second(self, path):
        self.second_cues = subtitles.load(path) if path else []
        self.second_path = path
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
        self._flash(L("Décalage : {value} s", value=f"{self.delay:+.1f}".replace(".", ",")), 1.2)

    def _auto_sync(self):
        if not self.cues:
            self._flash(L("Choisissez d'abord un fichier de sous-titres."))
            return
        path, cues = self.current(), list(self.cues)
        self._flash(L("Écoute de la voix…"), 30)

        def work():
            from . import soundprint
            try:
                offset = soundprint.subtitle_offset(path, cues)
            except Exception:  # noqa: BLE001
                offset = None
            self._sync_result = (path, offset)
            QTimer.singleShot(0, self, self._sync_done)
        threading.Thread(target=work, daemon=True).start()

    def _sync_done(self):
        path, offset = getattr(self, "_sync_result", (None, None))
        if path != self.current():
            return
        if offset is None:
            self._flash(L("Pas de décalage fiable trouvé : les sous-titres semblent déjà bien calés, ou la voix est trop couverte par la musique."), 4)
            return
        self.delay = 0.0
        self._shift(offset)
        self._flash(L("Sous-titres calés sur la voix : décalage de {value} s.", value=f"{offset:+.1f}".replace(".", ",")), 3)

    def _set_size(self, points):
        self.view.size_points = points
        QSettings().setValue("subtitleSize", points)
        self.view.relayout()

    def _mark_intro_start(self):
        self._intro_start = self.player.position() / 1000
        self._flash(L("Début de l'intro noté. Touchez à nouveau à la fin."))

    def _mark_intro_end(self):
        start = getattr(self, "_intro_start", 0.0)
        end = self.player.position() / 1000
        if end > start:
            self.intro = (start, end)
            QSettings().setValue("intro/" + self.current(), f"{start}|{end}")
            self._flash(L("Intro mémorisée pour cette série."))

    def _mark_recap(self):
        end = self.player.position() / 1000
        QSettings().setValue("recap/" + self.current(), end)
        self.recap = (0.0, end)
        self._flash(L("Récapitulatif mémorisé pour cet épisode."))

    def _screenshot(self):
        frame = self.player.videoSink().videoFrame() if self.player.videoSink() else None
        image = frame.toImage() if frame is not None and frame.isValid() else None
        if image is None or image.isNull():
            self._flash(L("Image impossible à enregistrer."))
            return
        folder = os.path.join(QStandardPaths.writableLocation(QStandardPaths.StandardLocation.PicturesLocation)
                              or os.path.expanduser("~"), "Cinevo")
        os.makedirs(folder, exist_ok=True)
        name = os.path.splitext(os.path.basename(self.current()))[0]
        target = os.path.join(folder, f"{name} {clock(self.player.position() / 1000).replace(':', '-')}.png")
        image.save(target)
        self._flash(L("Image enregistrée dans Images › Cinevo."))
