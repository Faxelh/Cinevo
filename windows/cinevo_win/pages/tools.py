"""Outils (comme sur iPhone) : compresser, couper un extrait, extraire le son, retirer un filigrane,
incruster des sous-titres. Le fichier d'origine n'est jamais modifié : une copie est créée à côté."""

import os
import threading
import time

from PySide6.QtCore import QSettings, Qt, Signal
from PySide6.QtGui import QColor, QPixmap
from PySide6.QtWidgets import (QCheckBox, QComboBox, QDoubleSpinBox, QFileDialog, QFrame, QGridLayout, QHBoxLayout, QLabel,
                               QProgressBar, QPushButton, QSizePolicy, QStackedWidget, QVBoxLayout, QWidget)

from .. import ffmpeg, squeezejob, theme, wmjob
from ..i18n import L
from ..util import clock, size
from .library import reveal
from .watermark_panel import WatermarkPanel


class _Drop(QFrame):
    """Zone où déposer (ou cliquer pour choisir) la vidéo."""
    dropped = Signal(list)
    clicked = Signal()
    KINDS = (".mp4", ".mov", ".m4v", ".mkv", ".webm", ".avi", ".m4a", ".mp3", ".wav", ".flac")

    def __init__(self):
        super().__init__()
        self.setObjectName("drop")
        self.setAcceptDrops(True)
        self.setCursor(Qt.CursorShape.PointingHandCursor)

    def _files(self, event):
        return [url.toLocalFile() for url in event.mimeData().urls() if url.toLocalFile().lower().endswith(self.KINDS)]

    def _over(self, on):
        self.setProperty("over", "true" if on else "false")
        self.style().unpolish(self)
        self.style().polish(self)

    def dragEnterEvent(self, event):
        if self.isEnabled() and self._files(event):
            event.acceptProposedAction()
            self._over(True)

    def dragLeaveEvent(self, _event):
        self._over(False)

    def dropEvent(self, event):
        self._over(False)
        paths = self._files(event)
        if paths:
            event.acceptProposedAction()
            self.dropped.emit(paths)

    def mouseReleaseEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton and self.rect().contains(event.position().toPoint()):
            self.clicked.emit()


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
        self.sources = []
        self.info = {}
        self.job = None
        self._gpu_asked = False
        self.tool = "compress"
        layout = QVBoxLayout(self)
        layout.setContentsMargins(28, 22, 28, 16)
        layout.setSpacing(14)
        title = QLabel(L("Outils"))
        title.setObjectName("title")
        layout.addWidget(title)
        if not ffmpeg.available():
            missing = QLabel(L("FFmpeg est introuvable : réinstallez Cinevo pour utiliser les outils."))
            missing.setObjectName("subtitle")
            layout.addWidget(missing)

        grid = QGridLayout()
        self.tools = [("compress", "\uE7B8", "#3B82F6", L("Compresser une copie"), L("Une ou plusieurs vidéos, taille au choix")),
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

        # Le fichier : zone de dépôt, puis aperçu une fois choisi.
        self.drop = _Drop()
        self.drop.dropped.connect(self.set_sources)
        self.drop.clicked.connect(self.pick)
        drop = QHBoxLayout(self.drop)
        drop.setContentsMargins(16, 14, 16, 14)
        drop.setSpacing(18)
        self.preview = QLabel()
        self.preview.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.preview.setFixedSize(192, 108)
        drop.addWidget(self.preview)
        names = QVBoxLayout()
        names.addStretch(1)
        self.source_label = QLabel(L("Déposez une vidéo ici"))
        self.source_label.setObjectName("section")
        self.source_label.setTextFormat(Qt.TextFormat.PlainText)
        self.source_label.setWordWrap(True)
        self.source_detail = QLabel(L("ou cliquez pour la choisir. L'original n'est jamais modifié."))
        self.source_detail.setObjectName("subtitle")
        names.addWidget(self.source_label)
        names.addWidget(self.source_detail)
        names.addStretch(1)
        drop.addLayout(names, 1)
        for label in (self.preview, self.source_label, self.source_detail):
            label.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self.pick_button = QPushButton(L("Choisir un fichier…"))
        self.pick_button.clicked.connect(self.pick)
        drop.addWidget(self.pick_button)
        layout.addWidget(self.drop)

        self.options = QStackedWidget()
        self.options.addWidget(self._compress_options())
        self.options.addWidget(self._clip_options())
        self.options.addWidget(self._audio_options())
        self.options.addWidget(self._watermark_options())
        self.options.addWidget(self._burn_options())
        layout.addWidget(self.options)

        self.gpu, self.thumb, self.squeezed = None, None, None
        self.gpu_box = QCheckBox()
        self.gpu_box.setChecked(QSettings().value("toolsGpu", True, type=bool))
        self.gpu_box.toggled.connect(lambda on: QSettings().setValue("toolsGpu", on))
        self.gpu_box.hide()
        layout.addWidget(self.gpu_box)

        # Déroulement et résultat
        self.run_card = QFrame()
        self.run_card.setObjectName("card")
        run_box = QVBoxLayout(self.run_card)
        run_box.setContentsMargins(18, 14, 18, 14)
        run_box.setSpacing(10)
        top = QHBoxLayout()
        self.status = QLabel("")
        self.status.setTextFormat(Qt.TextFormat.PlainText)
        self.status.setWordWrap(True)
        self.status.setStyleSheet("font-weight:600;")
        self.percent = QLabel("")
        self.percent.setObjectName("section")
        top.addWidget(self.status, 1)
        top.addWidget(self.percent)
        run_box.addLayout(top)
        self.progress = QProgressBar()
        self.progress.setRange(0, 1000)
        self.progress.setTextVisible(False)
        self.progress.setFixedHeight(8)
        run_box.addWidget(self.progress)
        bottom = QHBoxLayout()
        self.result = QLabel("")
        self.result.setObjectName("subtitle")
        self.play_button = QPushButton(L("Lire"))
        self.play_button.clicked.connect(lambda: self.window_.play_path(self.output))
        self.folder_button = QPushButton(L("Afficher dans l'Explorateur"))
        self.folder_button.clicked.connect(lambda: reveal(self.output))
        bottom.addWidget(self.result, 1)
        bottom.addWidget(self.play_button)
        bottom.addWidget(self.folder_button)
        run_box.addLayout(bottom)
        self.run_card.hide()
        layout.addWidget(self.run_card)
        layout.addStretch(1)

        run_row = QHBoxLayout()
        self.run_button = QPushButton(L("Créer la copie"))
        self.run_button.setObjectName("primary")
        self.run_button.setMinimumHeight(42)
        self.run_button.setEnabled(False)
        self.run_button.clicked.connect(self.run)
        self.cancel_button = QPushButton(L("Annuler"))
        self.cancel_button.setMinimumHeight(42)
        self.cancel_button.clicked.connect(lambda: self.job and self.job.cancel())
        self.cancel_button.hide()
        run_row.addStretch(1)
        run_row.addWidget(self.cancel_button)
        run_row.addWidget(self.run_button)
        layout.addLayout(run_row)
        self.output = None
        self.preview.setPixmap(self._placeholder())
        self.gpu_found.connect(self._gpu_ready)
        self.choose("compress")

    gpu_found = Signal(object)

    def showEvent(self, event):
        super().showEvent(event)
        if not self._gpu_asked and ffmpeg.available():
            self._gpu_asked = True
            threading.Thread(target=lambda: self.gpu_found.emit(ffmpeg.gpu_encoder()), daemon=True).start()

    def _gpu_ready(self, found):
        if found:
            self.gpu, brand = found
            self.gpu_box.setText(L("Utiliser la carte graphique {brand} (bien plus rapide)", brand=brand))
            self.gpu_box.setVisible(self.tool != "audio")

    @staticmethod
    def _placeholder():
        from ..util import placeholder, rounded
        return rounded(placeholder(192, 108), 192, 108, 12)

    # -- options ------------------------------------------------------------

    def _box(self):
        box = QFrame()
        box.setObjectName("card")
        layout = QVBoxLayout(box)
        layout.setContentsMargins(16, 14, 16, 14)
        return box, layout

    def _compress_options(self):
        box, layout = self._box()
        layout.setSpacing(12)
        self.choice = ("level", "balanced")
        self.levels = {}
        row = QHBoxLayout()
        row.setSpacing(10)
        for key, name, hint in (("light", L("Très compacte"), L("480p · fichier minuscule")),
                                ("balanced", L("Équilibrée"), L("720p · idéale pour partager")),
                                ("high", L("Haute qualité"), L("1080p · proche de l'original")),
                                ("same", L("Même définition"), L("Garde la résolution, fichier bien plus léger"))):
            button = self._choice_button(name, hint, ("level", key))
            row.addWidget(button, 1)
        layout.addLayout(row)
        row = QHBoxLayout()
        row.setSpacing(8)
        head = QLabel(L("Ou une taille à ne pas dépasser"))
        head.setObjectName("subtitle")
        row.addWidget(head)
        for limit in (8, 16, 25, 50, 100):
            button = QPushButton(L("{size} Mo", size=limit))
            button.setCheckable(True)
            button.setMinimumHeight(34)
            button.setStyleSheet(theme.toggle())
            button.clicked.connect(lambda _c=False, v=limit: self._choose_size(("limit", v * 1e6)))
            row.addWidget(button)
            self.levels[("limit", limit * 1e6)] = (button, None, None)
        row.addStretch(1)
        layout.addLayout(row)
        row = QHBoxLayout()
        self.hevc = QCheckBox(L("Format HEVC, plus léger"))
        self.hevc.setToolTip(L("Lu par les appareils récents. Désactivez-le pour un ancien ordinateur ou une vieille télé."))
        self.hevc.setChecked(QSettings().value("compressionHEVC", False, type=bool))
        self.hevc.toggled.connect(self._hevc_changed)
        self.estimate = QLabel("")
        self.estimate.setObjectName("section")
        row.addWidget(self.hevc)
        row.addStretch(1)
        row.addWidget(self.estimate)
        layout.addLayout(row)
        self._estimates()
        return box

    def _choice_button(self, name, hint, choice):
        button = QPushButton()
        button.setCheckable(True)
        button.setMinimumHeight(76)
        button.setObjectName("level")
        button.setStyleSheet("QPushButton#level { text-align:left; padding:10px 16px; border-radius:12px; }"
                             f"QPushButton#level:checked {{ border:2px solid {theme.accent()}; }}")
        button.clicked.connect(lambda _c=False: self._choose_size(choice))
        self.levels[choice] = (button, name, hint)
        return button

    def _choose_size(self, choice):
        self.choice = choice
        self._estimates()

    def _hevc_changed(self, on):
        QSettings().setValue("compressionHEVC", on)
        self._estimates()

    def _estimates(self):
        """Annonce la taille obtenue pour chaque choix, avant de lancer quoi que ce soit."""
        items = [squeezejob.source(path, info) for path, info in self.sources]
        before = sum(item.bytes for item in items)
        for choice, (button, name, hint) in self.levels.items():
            button.setChecked(choice == self.choice)
            plans = [squeezejob.plan(item, choice, self.hevc.isChecked()) for item in items]
            after = sum(plan.bytes if plan.useful else item.bytes for plan, item in zip(plans, items))
            useful = any(plan.useful for plan in plans)
            text = "" if not items else (f"≈ {size(after)}  (−{round((1 - after / before) * 100)} %)" if useful else
                                         L("Aucun gain") if any(plan.possible for plan in plans) else L("Trop longue pour cette taille."))
            if name:
                button.setText("\n".join(part for part in (name, hint, text) if part))
            if choice == self.choice:
                self.estimate.setText(text)
                self.useful = useful or not items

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
        self.watermark = WatermarkPanel()
        self.watermark.ready.connect(lambda _on: self._can_run())
        layout.addWidget(self.watermark, 1)
        return box

    def _can_run(self):
        self.run_button.setEnabled(bool(self.source) and (self.tool != "watermark" or bool(self.watermark.zones)))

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
        self.gpu_box.setVisible(bool(self.gpu) and key != "audio")
        # Le filigrane se trace sur l'image : il lui faut de la place ; les autres réglages restent compacts.
        for i in range(self.options.count()):
            self.options.widget(i).setVisible(i == self.options.currentIndex())
        self.options.setMinimumHeight(360 if key == "watermark" else 0)
        self.preview.setVisible(key != "watermark" or not self.source)
        self.layout().setStretchFactor(self.options, 100 if key == "watermark" else 0)
        self._can_run()
        # La recherche du logo ne démarre que si on en a besoin.
        if key == "watermark" and self.source and self.watermark.path != self.source and self.info.get("width"):
            self.watermark.open(self.source, self.info, self.thumb)
        self.options.setSizePolicy(QSizePolicy.Policy.Preferred, QSizePolicy.Policy.Expanding if key == "watermark"
                                   else QSizePolicy.Policy.Maximum)
        self.options.setMaximumHeight(16777215 if key == "watermark" else self.options.currentWidget().sizeHint().height())

    def open_with(self, path, key="compress"):
        self.set_source(path)
        self.choose(key)

    def pick(self):
        from ..engine import documents_dir
        paths, _ = QFileDialog.getOpenFileNames(self, L("Choisir un fichier"), documents_dir(),
                                                L("Vidéos et sons") + " (*.mp4 *.mov *.m4v *.mkv *.webm *.m4a *.mp3 *.wav *.flac)")
        if paths:
            self.set_sources(paths)

    def set_sources(self, paths):
        """Plusieurs vidéos : seule la compression les traite toutes, les autres outils prennent la première."""
        if self.job:
            self.window_.toast(L("Attendez la fin du travail en cours, ou annulez-le."))
            return
        self.set_source(paths[0])
        if len(paths) < 2:
            return
        for path in paths[1:]:
            info = ffmpeg.probe(path) if ffmpeg.available() else {}
            if info.get("width"):
                self.sources.append((path, info))
        if len(self.sources) > 1:
            self.source_label.setText(L("{count} vidéos", count=len(self.sources)))
            self.source_detail.setText(size(sum(squeezejob.source(p, i).bytes for p, i in self.sources)))
            self._estimates()
            self.choose("compress")

    def set_source(self, path):
        if self.job:
            self.window_.toast(L("Attendez la fin du travail en cours, ou annulez-le."))
            return
        self.source = path
        self.info = ffmpeg.probe(path) if ffmpeg.available() else {}
        self.sources = [(path, self.info)] if self.info.get("width") else []
        self.thumb = None
        self._estimates()
        duration = self.info.get("duration") or 0
        details = [clock(duration)]
        if self.info.get("width"):
            details.append(f"{self.info['width']} × {self.info['height']}")
        try:
            details.append(size(os.path.getsize(path)))
        except OSError:
            pass
        self.source_label.setText(os.path.basename(path))
        self.source_detail.setText("  ·  ".join(details))
        self.pick_button.setText(L("Changer…"))
        self.run_card.hide()
        self.run_button.setEnabled(True)
        self.preview.setPixmap(self._placeholder())
        self.clip_end.setValue(duration)
        self.clip_hint.setText(L("Durée de la vidéo : {time}", time=clock(duration)))
        from .. import subtitles
        found = subtitles.find(path)
        self.burn_path = found[0] if found else None
        self.burn_file.setText(os.path.basename(self.burn_path) if self.burn_path else L("Aucun sous-titre trouvé : choisissez un fichier."))
        if ffmpeg.available() and self.info.get("width"):
            from ..engine import cache_dir
            thumb = ffmpeg.thumbnail(path, os.path.join(cache_dir(), "outils"), width=960)
            self.thumb = thumb
            if thumb:
                from ..util import rounded
                self.preview.setPixmap(rounded(QPixmap(thumb), 192, 108, 12))
        self.choose(self.tool)

    def _pick_subtitles(self):
        path, _ = QFileDialog.getOpenFileName(self, L("Sous-titres"), os.path.dirname(self.source or ""), "Sous-titres (*.srt *.vtt)")
        if path:
            self.burn_path = path
            self.burn_file.setText(os.path.basename(path))

    def run(self, _checked=False, gpu="auto"):
        if not self.source:
            self.window_.toast(L("Choisissez d'abord un fichier."))
            return
        if self.job:
            return
        if gpu == "auto":
            gpu = self.gpu if self.gpu_box.isChecked() else None
        self.used_gpu = gpu if self.tool != "audio" else None
        base, ext = os.path.splitext(self.source)
        duration = self.info.get("duration") or 1
        job = None
        if self.tool == "compress":
            if not self.sources:
                self.window_.toast(L("Choisissez d'abord une vidéo."))
                return
            if not self.useful:
                self.window_.toast(L("Déjà aussi légère que possible : l'original est gardé."))
                return
            job = squeezejob.SqueezeJob([path for path, _info in self.sources], self.choice, self.hevc.isChecked(), gpu)
            self.used_gpu = None                     # ce travail se rabat lui-même sur le processeur
        elif self.tool == "clip":
            start, end = self.clip_start.value(), self.clip_end.value()
            if end <= start:
                self.window_.toast(L("La fin doit être après le début."))
                return
            args = ["-ss", f"{start:.2f}", "-i", self.source, "-t", f"{end - start:.2f}",
                    *ffmpeg.video_codec(20, "veryfast", gpu), "-c:a", "aac", "-movflags", "+faststart"]
            duration = end - start
            output = ffmpeg.unique(base + f" (extrait {clock(start).replace(':', 'h')}).mp4")
        elif self.tool == "audio":
            fmt = self.audio_format.currentData()
            codec = ["-c:a", "aac", "-b:a", "192k"] if fmt == "m4a" else ["-c:a", "libmp3lame", "-q:a", "2"]
            args = ["-i", self.source, "-vn", *codec]
            output = ffmpeg.unique(base + "." + fmt)
        elif self.tool == "watermark":
            if not self.watermark.zones:
                self.window_.toast(L("Touchez le logo sur l'image : Cinevo reconnaît sa forme et n'efface que lui."))
                return
            job = wmjob.WatermarkJob(self.source, ffmpeg.unique(base + " (sans filigrane).mp4"), self.watermark.zones,
                                     ffmpeg.video_codec(18, "veryfast", gpu))
        else:
            if not self.burn_path:
                self.window_.toast(L("Choisissez un fichier de sous-titres."))
                return
            escaped = self.burn_path.replace("\\", "/").replace(":", "\\:").replace("'", "\\'")
            style = f"FontName=Segoe UI,FontSize={self.burn_size.currentData()},Outline=2,Shadow=1,MarginV=28"
            args = ["-i", self.source, "-vf", f"subtitles='{escaped}':force_style='{style}'",
                    *ffmpeg.video_codec(20, gpu=gpu), "-c:a", "copy", "-movflags", "+faststart"]
            output = ffmpeg.unique(base + " (sous-titres incrustés).mp4")
        self.job = job or ffmpeg.Job(args, duration, output)
        self.job.progress.connect(self._progress)
        self.job.finished.connect(self._done)
        self.started = time.monotonic()
        self.progress.setValue(0)
        self.percent.setText("0 %")
        self.result.setText("")
        self.status.setText(L("En cours : {name}", name=os.path.basename(self.source)))
        for button in (self.play_button, self.folder_button, self.run_button):
            button.hide()
        self.drop.setEnabled(False)
        self.options.setEnabled(False)
        for button in self.tool_buttons.values():
            button.setEnabled(False)
        self.run_card.show()
        self.cancel_button.show()
        self.job.start()

    def _progress(self, value):
        self.progress.setValue(int(value * 1000))
        self.percent.setText(f"{int(value * 100)} %")
        elapsed = time.monotonic() - self.started
        if value > 0.01 and elapsed > 2:
            self.result.setText(L("encore {time}", time=clock(elapsed * (1 - value) / value)))

    def _done(self, ok, detail):
        cancelled = bool(self.job and self.job.cancelled)
        self.squeezed = getattr(self.job, "results", None)
        self.job = None
        if not ok and not cancelled and self.used_gpu:
            # La carte graphique refuse cette vidéo : on recommence sur le processeur, sans rien demander.
            self.run(gpu=None)
            return
        self.drop.setEnabled(True)
        self.options.setEnabled(True)
        for button in self.tool_buttons.values():
            button.setEnabled(True)
        self.run_button.show()
        self.cancel_button.hide()
        if cancelled:
            self.run_card.hide()
            return
        if not ok:
            self.percent.setText("")
            self.result.setText("")
            self.status.setText(detail[:300] if self.squeezed else L("Échec : {error}", error=detail[:300]))
            return
        self.output = detail
        self.progress.setValue(1000)
        self.percent.setText("100 %")
        self.status.setText(L("Terminé : {name}", name=os.path.basename(detail)))
        self.result.setText(self._gain(detail))
        self.play_button.show()
        self.folder_button.show()
        self.window_.toast(L("Copie créée : {name}", name=os.path.basename(detail)))
        self.window_.engine.refresh_library(force=True)

    def _gain(self, output):
        """« 2,6 Go → 310 Mo (−88 %) »."""
        try:
            if not self.squeezed:
                return size(os.path.getsize(output))
            made = [(source, copy) for source, copy, _reason in self.squeezed if copy]
            before, after = sum(os.path.getsize(source) for source, _copy in made), sum(os.path.getsize(copy) for _source, copy in made)
        except OSError:
            return ""
        text = f"{size(before)} → {size(after)}  (−{round((1 - after / max(1, before)) * 100)} %)"
        kept = len(self.squeezed) - len(made)
        return text + ("  ·  " + L("{count} vidéo(s) déjà légère(s), gardée(s) telles quelles", count=kept) if kept else "")
