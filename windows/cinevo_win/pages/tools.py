"""Outils (comme sur iPhone) : compresser, couper un extrait, extraire le son, retirer un filigrane,
incruster des sous-titres. Le fichier d'origine n'est jamais modifié : une copie est créée à côté."""

import os

from PySide6.QtCore import QPoint, QRect, QSettings, Qt
from PySide6.QtGui import QColor, QPainter, QPen, QPixmap
from PySide6.QtWidgets import (QComboBox, QDoubleSpinBox, QFileDialog, QFrame, QGridLayout, QHBoxLayout, QLabel,
                               QProgressBar, QPushButton, QStackedWidget, QVBoxLayout, QWidget)

from .. import ffmpeg
from ..i18n import L
from ..util import clock, size


class _ZonePicker(QLabel):
    """Image de la vidéo sur laquelle on trace le rectangle du filigrane à retirer."""

    def __init__(self):
        super().__init__()
        self.setMinimumSize(480, 270)
        self.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.setStyleSheet("background:#000; border-radius:10px;")
        self.source = None
        self.rect_ = QRect()
        self._origin = None

    def set_image(self, pixmap):
        self.source = pixmap
        self.rect_ = QRect()
        self.update()

    def _frame(self):
        if not self.source:
            return QRect()
        scaled = self.source.size().scaled(self.size(), Qt.AspectRatioMode.KeepAspectRatio)
        return QRect((self.width() - scaled.width()) // 2, (self.height() - scaled.height()) // 2, scaled.width(), scaled.height())

    def mousePressEvent(self, event):
        self._origin = event.position().toPoint()
        self.rect_ = QRect(self._origin, self._origin)

    def mouseMoveEvent(self, event):
        if self._origin is not None:
            self.rect_ = QRect(self._origin, event.position().toPoint()).normalized().intersected(self._frame())
            self.update()

    def mouseReleaseEvent(self, event):
        self._origin = None

    def paintEvent(self, event):
        painter = QPainter(self)
        frame = self._frame()
        if self.source:
            painter.drawPixmap(frame, self.source)
        else:
            painter.setPen(QColor("#888"))
            painter.drawText(self.rect(), Qt.AlignmentFlag.AlignCenter, L("Choisissez une vidéo"))
        if not self.rect_.isEmpty():
            painter.setPen(QPen(QColor("#14B8A6"), 2))
            painter.fillRect(self.rect_, QColor(20, 184, 166, 70))
            painter.drawRect(self.rect_)

    def zone(self, width, height):
        """Rectangle dans les pixels de la vidéo."""
        frame = self._frame()
        if self.rect_.isEmpty() or frame.isEmpty():
            return None
        sx, sy = width / frame.width(), height / frame.height()
        x, y = int((self.rect_.x() - frame.x()) * sx), int((self.rect_.y() - frame.y()) * sy)
        w, h = int(self.rect_.width() * sx), int(self.rect_.height() * sy)
        x, y = max(1, x), max(1, y)
        w, h = min(w, width - x - 1), min(h, height - y - 1)
        return (x, y, w, h) if w > 4 and h > 4 else None


class _ToolCard(QPushButton):
    """Carte d'outil : pastille colorée avec son icône, nom et explication."""

    def __init__(self, glyph, color, name, hint):
        super().__init__()
        from .. import theme
        self.setCheckable(True)
        self.setMinimumHeight(78)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setObjectName("toolCard")
        tint = QColor(color)
        self.setStyleSheet(
            f"QPushButton#toolCard {{ text-align:left; padding:0; border-radius:14px; }}"
            f"QPushButton#toolCard:checked {{ border:2px solid {color};"
            f" background: rgba({tint.red()},{tint.green()},{tint.blue()},0.12); }}")
        row = QHBoxLayout(self)
        row.setContentsMargins(14, 10, 14, 10)
        row.setSpacing(14)
        badge = QLabel(glyph)
        badge.setFont(theme.icon_font(22))
        badge.setAlignment(Qt.AlignmentFlag.AlignCenter)
        badge.setFixedSize(46, 46)
        badge.setStyleSheet(f"background:{color}; color:white; border-radius:13px;")
        text = QLabel(f"<div style='font-size:14px; font-weight:600'>{name}</div>"
                      f"<div style='color:{theme.colors()['muted']}; font-size:12px'>{hint}</div>")
        text.setWordWrap(True)
        for label in (badge, text):
            label.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
            row.addWidget(label)
        row.setStretch(1, 1)


class ToolsPage(QWidget):
    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.setObjectName("page")
        self.source = None
        self.info = {}
        self.job = None
        layout = QVBoxLayout(self)
        layout.setContentsMargins(28, 22, 28, 16)
        title = QLabel(L("Outils"))
        title.setObjectName("title")
        layout.addWidget(title)
        if not ffmpeg.available():
            missing = QLabel(L("FFmpeg est introuvable : réinstallez Cinevo pour utiliser les outils."))
            missing.setObjectName("subtitle")
            layout.addWidget(missing)

        grid = QGridLayout()
        self.tools = [("compress", "\uE7B8", "#3B82F6", L("Compresser une copie"), L("Vidéo plus légère, même durée")),
                      ("clip", "\uE8C6", "#F59E0B", L("Couper un extrait…"), L("Garder seulement un passage")),
                      ("audio", "\uE8D6", "#EC4899", L("Extraire le son"), L("La bande son en M4A ou MP3")),
                      ("watermark", "\uE771", "#8B5CF6", L("Retirer un filigrane…"), L("Effacer un logo ou un nom d'utilisateur")),
                      ("burn", "\uE7F0", "#10B981", L("Incruster les sous-titres"), L("Les sous-titres font partie de l'image"))]
        self.tool_buttons = {}
        grid.setSpacing(10)
        for i, (key, glyph, color, name, hint) in enumerate(self.tools):
            card = _ToolCard(glyph, color, name, hint)
            card.clicked.connect(lambda _c=False, k=key: self.choose(k))
            grid.addWidget(card, i // 3, i % 3)
            self.tool_buttons[key] = card
        layout.addLayout(grid)

        source_row = QHBoxLayout()
        self.source_label = QLabel(L("Aucune vidéo choisie"))
        self.source_label.setObjectName("subtitle")
        pick = QPushButton(L("Choisir un fichier…"))
        pick.clicked.connect(self.pick)
        source_row.addWidget(self.source_label, 1)
        source_row.addWidget(pick)
        layout.addLayout(source_row)

        self.options = QStackedWidget()
        self.options.addWidget(self._compress_options())
        self.options.addWidget(self._clip_options())
        self.options.addWidget(self._audio_options())
        self.options.addWidget(self._watermark_options())
        self.options.addWidget(self._burn_options())
        layout.addWidget(self.options, 1)

        run_row = QHBoxLayout()
        self.progress = QProgressBar()
        self.progress.setRange(0, 1000)
        self.progress.setTextVisible(False)
        self.status = QLabel("")
        self.status.setObjectName("subtitle")
        self.run_button = QPushButton(L("Créer la copie"))
        self.run_button.setObjectName("primary")
        self.run_button.clicked.connect(self.run)
        self.cancel_button = QPushButton(L("Annuler"))
        self.cancel_button.clicked.connect(lambda: self.job and self.job.cancel())
        self.cancel_button.hide()
        run_row.addWidget(self.status, 1)
        run_row.addWidget(self.progress, 1)
        run_row.addWidget(self.cancel_button)
        run_row.addWidget(self.run_button)
        layout.addLayout(run_row)
        self.choose("compress")

    # -- options ------------------------------------------------------------

    def _box(self):
        box = QFrame()
        box.setObjectName("card")
        layout = QVBoxLayout(box)
        layout.setContentsMargins(16, 14, 16, 14)
        return box, layout

    def _compress_options(self):
        box, layout = self._box()
        self.compress_level = QComboBox()
        for label, crf, height in ((L("Légère (qualité presque identique)"), 23, None), (L("Moyenne"), 27, 1080),
                                   (L("Forte (pour envoyer)"), 31, 720)):
            self.compress_level.addItem(label, (crf, height))
        self.compress_level.setCurrentIndex(1)
        layout.addWidget(QLabel(L("Niveau")))
        layout.addWidget(self.compress_level)
        layout.addStretch(1)
        return box

    def _clip_options(self):
        box, layout = self._box()
        row = QHBoxLayout()
        self.clip_start = QDoubleSpinBox()
        self.clip_end = QDoubleSpinBox()
        for spin in (self.clip_start, self.clip_end):
            spin.setDecimals(1)
            spin.setSuffix(" s")
            spin.setRange(0, 86400)
        row.addWidget(QLabel(L("Début")))
        row.addWidget(self.clip_start)
        row.addWidget(QLabel(L("Fin")))
        row.addWidget(self.clip_end)
        self.clip_hint = QLabel("")
        self.clip_hint.setObjectName("subtitle")
        layout.addLayout(row)
        layout.addWidget(self.clip_hint)
        layout.addStretch(1)
        return box

    def _audio_options(self):
        box, layout = self._box()
        self.audio_format = QComboBox()
        self.audio_format.addItem("M4A (AAC)", "m4a")
        self.audio_format.addItem("MP3", "mp3")
        layout.addWidget(QLabel(L("Format")))
        layout.addWidget(self.audio_format)
        layout.addStretch(1)
        return box

    def _watermark_options(self):
        box, layout = self._box()
        hint = QLabel(L("Tracez un rectangle autour du filigrane sur l'image : Cinevo l'efface sur toute la vidéo."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        self.zone = _ZonePicker()
        layout.addWidget(hint)
        layout.addWidget(self.zone, 1)
        return box

    def _burn_options(self):
        box, layout = self._box()
        row = QHBoxLayout()
        self.burn_file = QLabel(L("Sous-titres trouvés à côté de la vidéo"))
        self.burn_file.setObjectName("subtitle")
        pick = QPushButton(L("Autre fichier…"))
        pick.clicked.connect(self._pick_subtitles)
        row.addWidget(self.burn_file, 1)
        row.addWidget(pick)
        layout.addLayout(row)
        self.burn_size = QComboBox()
        for points in (18, 22, 26, 32):
            self.burn_size.addItem(str(points), points)
        self.burn_size.setCurrentIndex(2)
        layout.addWidget(QLabel(L("Taille du texte")))
        layout.addWidget(self.burn_size)
        layout.addStretch(1)
        self.burn_path = None
        return box

    # -- actions ----------------------------------------------------------------

    def choose(self, key):
        self.tool = key
        for name, button in self.tool_buttons.items():
            button.setChecked(name == key)
        self.options.setCurrentIndex([t[0] for t in self.tools].index(key))
        self.run_button.setText(L("Extraire le son") if key == "audio" else L("Créer la copie"))

    def open_with(self, path, key="compress"):
        self.set_source(path)
        self.choose(key)

    def pick(self):
        from ..engine import documents_dir
        path, _ = QFileDialog.getOpenFileName(self, L("Choisir un fichier"), documents_dir(),
                                              "Vidéos et sons (*.mp4 *.mov *.m4v *.mkv *.webm *.m4a *.mp3 *.wav *.flac)")
        if path:
            self.set_source(path)

    def set_source(self, path):
        self.source = path
        self.info = ffmpeg.probe(path) if ffmpeg.available() else {}
        duration = self.info.get("duration") or 0
        details = [os.path.basename(path), clock(duration)]
        try:
            details.append(size(os.path.getsize(path)))
        except OSError:
            pass
        self.source_label.setText("  ·  ".join(details))
        self.clip_end.setValue(duration)
        self.clip_hint.setText(L("Durée de la vidéo : {time}", time=clock(duration)))
        from .. import subtitles
        found = subtitles.find(path)
        self.burn_path = found[0] if found else None
        self.burn_file.setText(os.path.basename(self.burn_path) if self.burn_path else L("Aucun sous-titre trouvé : choisissez un fichier."))
        if ffmpeg.available() and self.info.get("width"):
            from ..engine import cache_dir
            thumb = ffmpeg.thumbnail(path, os.path.join(cache_dir(), "outils"), width=960)
            self.zone.set_image(QPixmap(thumb) if thumb else None)

    def _pick_subtitles(self):
        path, _ = QFileDialog.getOpenFileName(self, L("Sous-titres"), os.path.dirname(self.source or ""), "Sous-titres (*.srt *.vtt)")
        if path:
            self.burn_path = path
            self.burn_file.setText(os.path.basename(path))

    def run(self):
        if not self.source:
            self.window_.toast(L("Choisissez d'abord un fichier."))
            return
        if self.job:
            return
        base, ext = os.path.splitext(self.source)
        duration = self.info.get("duration") or 1
        if self.tool == "compress":
            crf, height = self.compress_level.currentData()
            vf = ["-vf", f"scale=-2:'min({height},ih)'"] if height else []
            args = ["-i", self.source, *vf, "-c:v", "libx264", "-preset", "medium", "-crf", str(crf),
                    "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart"]
            output = ffmpeg.unique(base + " (compressée).mp4")
        elif self.tool == "clip":
            start, end = self.clip_start.value(), self.clip_end.value()
            if end <= start:
                self.window_.toast(L("La fin doit être après le début."))
                return
            args = ["-ss", f"{start:.2f}", "-i", self.source, "-t", f"{end - start:.2f}", "-c:v", "libx264",
                    "-preset", "veryfast", "-crf", "20", "-c:a", "aac", "-movflags", "+faststart"]
            duration = end - start
            output = ffmpeg.unique(base + f" (extrait {clock(start).replace(':', 'h')}).mp4")
        elif self.tool == "audio":
            fmt = self.audio_format.currentData()
            codec = ["-c:a", "aac", "-b:a", "192k"] if fmt == "m4a" else ["-c:a", "libmp3lame", "-q:a", "2"]
            args = ["-i", self.source, "-vn", *codec]
            output = ffmpeg.unique(base + "." + fmt)
        elif self.tool == "watermark":
            zone = self.zone.zone(self.info.get("width") or 0, self.info.get("height") or 0)
            if not zone:
                self.window_.toast(L("Tracez d'abord le rectangle du filigrane sur l'image."))
                return
            x, y, w, h = zone
            args = ["-i", self.source, "-vf", f"delogo=x={x}:y={y}:w={w}:h={h}", "-c:v", "libx264", "-preset", "medium",
                    "-crf", "20", "-c:a", "copy", "-movflags", "+faststart"]
            output = ffmpeg.unique(base + " (sans filigrane).mp4")
        else:
            if not self.burn_path:
                self.window_.toast(L("Choisissez un fichier de sous-titres."))
                return
            escaped = self.burn_path.replace("\\", "/").replace(":", "\\:").replace("'", "\\'")
            style = f"FontName=Segoe UI,FontSize={self.burn_size.currentData()},Outline=2,Shadow=1,MarginV=28"
            args = ["-i", self.source, "-vf", f"subtitles='{escaped}':force_style='{style}'", "-c:v", "libx264",
                    "-preset", "medium", "-crf", "20", "-c:a", "copy", "-movflags", "+faststart"]
            output = ffmpeg.unique(base + " (sous-titres incrustés).mp4")
        self.job = ffmpeg.Job(args, duration, output)
        self.job.progress.connect(lambda value: self.progress.setValue(int(value * 1000)))
        self.job.finished.connect(self._done)
        self.progress.setValue(0)
        self.status.setText(L("En cours…"))
        self.run_button.setEnabled(False)
        self.cancel_button.show()
        self.job.start()

    def _done(self, ok, detail):
        self.job = None
        self.run_button.setEnabled(True)
        self.cancel_button.hide()
        if ok:
            self.progress.setValue(1000)
            self.status.setText(L("Terminé : {name}", name=os.path.basename(detail)))
            self.window_.toast(L("Copie créée : {name}", name=os.path.basename(detail)))
            self.window_.engine.refresh_library(force=True)
        else:
            self.status.setText(L("Échec : {error}", error=detail[:200]))
