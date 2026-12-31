"""Outils (comme sur iPhone) : compresser, couper un extrait, extraire le son, retirer un filigrane,
incruster des sous-titres. Le fichier d'origine n'est jamais modifié : une copie est créée à côté."""

import os
import re
import tempfile
import threading
import time

from PySide6.QtCore import QSettings, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QPixmap, QValidator
from PySide6.QtWidgets import (QCheckBox, QComboBox, QDoubleSpinBox, QFileDialog, QFrame, QGridLayout, QHBoxLayout, QLabel,
                               QProgressBar, QPushButton, QSizePolicy, QStackedWidget, QVBoxLayout, QWidget)

from .. import ffmpeg, squeezejob, theme, wmjob
from ..i18n import L
from ..util import clock, size
from .library import reveal
from .watermark_panel import WatermarkPanel

PLAIN_SOUND = ("aac", "mp3", "ac3", "eac3", "alac")       # sons qu'un MP4 garde tels quels et que tout le monde lit


class _TimeBox(QDoubleSpinBox):
    """Un instant, écrit comme dans le lecteur : 1:23,4. On peut aussi taper « 83 » ou « 1:23 »."""
    TIME = re.compile(r"\s*(?:(\d+):)?(?:(\d+):)?(\d*)(?:[.,](\d*))?\s*")

    def __init__(self):
        super().__init__()
        self.setDecimals(1)
        self.setRange(0, 0)
        self.setSingleStep(1)
        self.setMinimumWidth(120)
        self.setKeyboardTracking(False)

    def textFromValue(self, value):
        tenths = round(value * 10)
        return f"{clock(tenths // 10)},{tenths % 10}"

    def valueFromText(self, text):
        match = self.TIME.fullmatch(text)
        if not match:
            return self.value()
        first, second, last, rest = match.groups()
        whole = [int(part) for part in (first, second, last) if part]
        total = 0
        for part in whole:
            total = total * 60 + part
        return total + float("0." + (rest or "0"))

    def validate(self, text, at):
        return (QValidator.State.Acceptable if self.TIME.fullmatch(text) and any(c.isdigit() for c in text)
                else QValidator.State.Intermediate if self.TIME.fullmatch(text) else QValidator.State.Invalid, text, at)


class _Drop(QFrame):
    """Zone où déposer (ou cliquer pour choisir) la vidéo."""
    dropped = Signal(list)
    clicked = Signal()
    KINDS = (".mp4", ".mov", ".m4v", ".mkv", ".webm", ".avi", ".ts", ".3gp", ".m4a", ".mp3", ".wav", ".flac", ".ogg", ".opus")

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
                      ("audio", "\uE8D6", "#EC4899", L("Extraire le son"), L("La bande son en M4A, MP3 ou WAV")),
                      ("watermark", "\uE771", "#8B5CF6", L("Retirer un filigrane…"), L("Effacer un logo ou un nom d'utilisateur")),
                      ("burn", "\uE7F0", "#10B981", L("Incruster les sous-titres"), L("Les sous-titres font partie de l'image"))]
        self.tool_buttons = {}
        grid.setSpacing(10)
        for i, (key, glyph, color, name, hint) in enumerate(self.tools):
            card = _ToolCard(glyph, color, name, hint)
            card.clicked.connect(lambda _c=False, k=key: self.choose(k))
            grid.addWidget(card, i // 3, i % 3)
            self.tool_buttons[key] = card
        # Extra : ne touche à aucun fichier, s'ouvre dans sa propre fenêtre.
        self.body_card = _ToolCard("\uE77B", "#22C55E", L("Calculer mon IMC"), L("Indice de masse corporelle, avec votre taille et votre poids"))
        self.body_card.setCheckable(False)
        self.body_card.clicked.connect(self.open_body_mass)
        grid.addWidget(self.body_card, len(self.tools) // 3, len(self.tools) % 3)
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
        self.why = QLabel("")
        self.why.setObjectName("subtitle")
        self.why.setWordWrap(True)
        run_row.addWidget(self.why, 1)
        self.run_button = QPushButton(L("Créer la copie"))
        self.run_button.setObjectName("primary")
        self.run_button.setMinimumHeight(42)
        self.run_button.setEnabled(False)
        self.run_button.clicked.connect(self.run)
        self.cancel_button = QPushButton(L("Annuler"))
        self.cancel_button.setMinimumHeight(42)
        self.cancel_button.clicked.connect(lambda: self.job and self.job.cancel())
        self.cancel_button.hide()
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
        self.choice = self._last_choice()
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
        QSettings().setValue("toolsCompress", f"{choice[0]}|{choice[1]}")
        self._estimates()

    @staticmethod
    def _last_choice():
        kind, _, value = str(QSettings().value("toolsCompress", "")).partition("|")
        if kind == "limit" and value.replace(".", "").isdigit() and float(value) in (8e6, 16e6, 25e6, 50e6, 100e6):
            return "limit", float(value)
        return "level", value if value in ("light", "balanced", "high", "same") else "balanced"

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
        if hasattr(self, "why"):
            self._can_run()

    def _clip_options(self):
        box, layout = self._box()
        row = QHBoxLayout()
        row.setSpacing(18)
        self.clip_start, self.clip_end = _TimeBox(), _TimeBox()
        self.clip_images = {}
        for name, spin in ((L("Début"), self.clip_start), (L("Fin"), self.clip_end)):
            image = QLabel()
            image.setFixedSize(176, 99)
            image.setAlignment(Qt.AlignmentFlag.AlignCenter)
            column = QVBoxLayout()
            column.addWidget(QLabel(name))
            column.addWidget(spin)
            column.addStretch(1)
            row.addWidget(image)
            row.addLayout(column)
            self.clip_images[spin] = image
            spin.valueChanged.connect(self._clip_changed)
        row.addStretch(1)
        self.clip_hint = QLabel("")
        self.clip_hint.setObjectName("section")
        row.addWidget(self.clip_hint)
        layout.addLayout(row)
        # Les images du début et de la fin suivent la saisie, sans bloquer la fenêtre.
        self.clip_later = QTimer(self, singleShot=True, interval=250)
        self.clip_later.timeout.connect(self._clip_preview)
        self.clip_turn = 0
        self.clip_ready.connect(self._clip_shown)
        return box

    clip_ready = Signal(int, object, bytes)

    def _clip_changed(self, _value=0):
        length = self.clip_end.value() - self.clip_start.value()
        self.clip_hint.setText(L("Extrait de {time}", time=clock(round(length))) if length > 0 else L("La fin doit être après le début."))
        self.clip_later.start()
        self._can_run()

    def _clip_preview(self):
        if self.tool != "clip" or not self.source or not self.info.get("width"):
            return
        self.clip_turn += 1
        turn, path, last = self.clip_turn, self.source, max(0, (self.info.get("duration") or 0) - .15)
        moments = [(spin, min(spin.value(), last)) for spin in self.clip_images]

        def work():
            for spin, at in moments:
                if turn != self.clip_turn:
                    return
                try:
                    data = ffmpeg.run(["-v", "error", "-ss", f"{at:.2f}", "-i", path, "-frames:v", "1", "-vf", "scale=352:-2",
                                       "-f", "image2pipe", "-c:v", "mjpeg", "-"], timeout=20).stdout
                except Exception:  # noqa: BLE001
                    data = b""
                self.clip_ready.emit(turn, spin, data)
        threading.Thread(target=work, daemon=True).start()

    def _clip_shown(self, turn, spin, data):
        pixmap = QPixmap()
        if turn == self.clip_turn and pixmap.loadFromData(data):
            from ..util import rounded
            self.clip_images[spin].setPixmap(rounded(pixmap, 176, 99, 10))

    def _audio_options(self):
        box, layout = self._box()
        self.audio_format = QComboBox()
        for name, key in ((L("M4A · lu partout, sans perte si la vidéo est déjà en AAC"), "m4a"), (L("MP3 · pour les vieux appareils"), "mp3"),
                          (L("WAV · pour le montage, fichier lourd"), "wav")):
            self.audio_format.addItem(name, key)
        self.audio_format.setCurrentIndex(max(0, self.audio_format.findData(QSettings().value("toolsAudio", "m4a"))))
        self.audio_format.currentIndexChanged.connect(lambda _i: QSettings().setValue("toolsAudio", self.audio_format.currentData()))
        layout.addWidget(QLabel(L("Format")))
        layout.addWidget(self.audio_format)
        return box

    def _watermark_options(self):
        box, layout = self._box()
        self.watermark = WatermarkPanel()
        self.watermark.ready.connect(lambda _on: self._can_run())
        layout.addWidget(self.watermark, 1)
        return box

    def _can_run(self):
        why = self._obstacle()
        self.run_button.setEnabled(not why)
        self.why.setText(why if self.source else "")

    def _obstacle(self):
        """Pourquoi cet outil ne peut pas servir maintenant, ou une chaîne vide."""
        if not ffmpeg.available():
            return L("FFmpeg est introuvable : réinstallez Cinevo pour utiliser les outils.")
        if not self.source:
            return L("Choisissez d'abord un fichier.")
        if not self.info.get("duration"):
            return L("Ce fichier est abîmé ou incomplet.")
        if self.tool == "audio":
            return "" if self.info.get("audio") else L("Cette vidéo n'a pas de son.")
        if self.tool == "clip":
            return "" if self.clip_end.value() > self.clip_start.value() else L("La fin doit être après le début.")
        if not self.info.get("width"):
            return L("Cet outil est fait pour les vidéos : ce fichier ne contient que du son.")
        if self.tool == "compress" and not self.useful:
            return L("Déjà aussi légère que possible : l'original est gardé.")
        if self.tool == "watermark" and not self.watermark.zones:
            return L("Touchez le logo sur l'image pour continuer.") if self.watermark.idle else L("Recherche du filigrane…")
        if self.tool == "burn" and not self.burn_path:
            return L("Choisissez un fichier de sous-titres.")
        return ""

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
        # Part de la hauteur de l'image : la même taille à l'œil en 480p et en 4K, en paysage et debout.
        for name, share in ((L("Petite"), 12), (L("Moyenne"), 15), (L("Grande"), 19), (L("Très grande"), 24)):
            self.burn_size.addItem(name, share)
        self.burn_look = QComboBox()
        for name, key in ((L("Contour"), "outline"), (L("Bandeau sombre"), "box"), (L("Jaune cinéma"), "yellow")):
            self.burn_look.addItem(name, key)
        self.burn_place = QComboBox()
        for name, key in ((L("En bas"), 2), (L("En haut"), 8)):
            self.burn_place.addItem(name, key)
        line = QHBoxLayout()
        for title, combo, key, normal in ((L("Taille du texte"), self.burn_size, "toolsBurnSize", 15),
                                          (L("Style"), self.burn_look, "toolsBurnLook", "outline"),
                                          (L("Position"), self.burn_place, "toolsBurnPlace", 2)):
            combo.setCurrentIndex(max(0, combo.findData(QSettings().value(key, normal, type=type(normal)))))
            combo.currentIndexChanged.connect(lambda _i, c=combo, k=key: QSettings().setValue(k, c.currentData()))
            column = QVBoxLayout()
            column.addWidget(QLabel(title))
            column.addWidget(combo)
            line.addLayout(column, 1)
        layout.addLayout(line)
        self.burn_path = None
        return box

    # -- actions ----------------------------------------------------------------

    def busy(self):
        return self.job is not None

    def release(self):
        """Fermeture de Cinevo : le travail en cours s'arrête, sans laisser de copie à moitié faite."""
        self.watermark.close_video()
        job, self.job = self.job, None
        if job:
            job.finished.disconnect(self._done)
            job.cancel()
            end = time.monotonic() + 3
            while time.monotonic() < end and any(t.name == "outil" and t.is_alive() for t in threading.enumerate()):
                time.sleep(.05)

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
        if key == "clip":
            self.clip_later.start()
        # La recherche du logo ne démarre que si on en a besoin.
        if key == "watermark" and self.source and self.watermark.path != self.source and self.info.get("width"):
            self.watermark.open(self.source, self.info, self.thumb)
        self.options.setSizePolicy(QSizePolicy.Policy.Preferred, QSizePolicy.Policy.Expanding if key == "watermark"
                                   else QSizePolicy.Policy.Maximum)
        self.options.setMaximumHeight(16777215 if key == "watermark" else self.options.currentWidget().sizeHint().height())

    def open_body_mass(self):
        from .bodymass import BodyMassDialog
        BodyMassDialog(self.window_).exec()

    def open_with(self, path, key="compress"):
        self.set_source(path)
        self.choose(key)

    def pick(self):
        from ..engine import documents_dir
        paths, _ = QFileDialog.getOpenFileNames(self, L("Choisir un fichier"), documents_dir(),
                                                L("Vidéos et sons") + " (" + " ".join("*" + kind for kind in _Drop.KINDS) + ")")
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
        self.preview.setPixmap(self._placeholder())
        for spin in (self.clip_start, self.clip_end):
            spin.setRange(0, duration)
            self.clip_images[spin].setVisible(bool(self.info.get("width")))
            self.clip_images[spin].clear()
        self.clip_start.setValue(0)
        self.clip_end.setValue(duration)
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
        path, _ = QFileDialog.getOpenFileName(self, L("Sous-titres"), os.path.dirname(self.source or ""), L("Sous-titres") + " (*.srt *.vtt)")
        if path:
            self.burn_path = path
            self.burn_file.setText(os.path.basename(path))
            self._can_run()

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
        job, folder = None, None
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
            cut = ["-ss", f"{start:.2f}", "-i", self.source, "-t", f"{end - start:.2f}"]
            video = bool(self.info.get("width"))
            if video:
                args = [*cut, "-map", "0:v:0", "-map", "0:a:0?", *ffmpeg.video_codec(18, "veryfast", gpu), "-c:a", "aac", "-b:a", "192k",
                        "-movflags", "+faststart"]
            else:
                self.used_gpu = None
                args = [*cut, "-vn", *self._sound(ext.lstrip(".").lower())[0]]
            duration = end - start
            kind = ".mp4" if video else "." + self._sound(ext.lstrip(".").lower())[1]
            output = ffmpeg.unique(base + " " + L("(extrait {time})", time=clock(start).replace(":", "-")) + kind)
        elif self.tool == "audio":
            fmt = self.audio_format.currentData()
            codec, _kind = self._sound(fmt)
            if fmt == "m4a" and self.info.get("soundcodec") == "aac":
                codec = ["-c:a", "copy", "-movflags", "+faststart"]       # recopié tel quel : instantané et sans perte
            args = ["-i", self.source, "-map", "0:a:0", "-vn", *codec]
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
            from .. import subtitles
            cues = subtitles.load(self.burn_path)
            if not cues:
                self.window_.toast(L("Ce fichier de sous-titres est vide ou illisible."))
                return
            # Copie au nom simple : une apostrophe ou une virgule dans « L'été.srt » bloquait FFmpeg.
            folder = tempfile.mkdtemp(prefix="cinevo-")
            subtitles.write_srt(cues, os.path.join(folder, "st.srt"))
            sound = ["-c:a", "copy"] if self.info.get("soundcodec") in PLAIN_SOUND else ["-c:a", "aac", "-b:a", "192k"]
            args = ["-i", os.path.abspath(self.source), "-map", "0:v:0", "-map", "0:a:0?", "-vf", f"subtitles=st.srt:force_style='{self._burn_style()}'",
                    *ffmpeg.video_codec(18, gpu=gpu), *sound, "-movflags", "+faststart"]
            output = ffmpeg.unique(os.path.abspath(base) + " " + L("(sous-titres incrustés)") + ".mp4")
        self.job = job or ffmpeg.Job(args, duration, output, folder)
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

    @staticmethod
    def _sound(kind):
        """(options d'encodage, extension) pour un fichier son."""
        return {"mp3": (["-c:a", "libmp3lame", "-q:a", "0"], "mp3"), "wav": (["-c:a", "pcm_s16le"], "wav"),
                "flac": (["-c:a", "flac"], "flac")}.get(kind, (["-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart"], "m4a"))

    def _burn_style(self):
        """Style des sous-titres. libass compte sur une image de 288 lignes : sur une vidéo debout, on réduit d'autant."""
        width, height = self.info.get("width") or 16, self.info.get("height") or 9
        upright = max(.5, min(1, width / height * 1.5))
        look = self.burn_look.currentData()
        parts = ["FontName=Segoe UI", f"FontSize={self.burn_size.currentData() * upright:.1f}", f"Alignment={self.burn_place.currentData()}",
                 "MarginV=" + str(round(18 if height <= width else 40)), "MarginL=14", "MarginR=14",
                 "PrimaryColour=" + ("&H0000E5FF" if look == "yellow" else "&H00FFFFFF")]
        parts += ["BorderStyle=3", "Outline=3", "Shadow=0", "OutlineColour=&H70000000"] if look == "box" else \
                 ["BorderStyle=1", "Outline=1.3", "Shadow=0.6", "OutlineColour=&H00000000", "BackColour=&H80000000"]
        return ",".join(parts)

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
        return text + (("  ·  " + L("{count} vidéo(s) déjà légère(s), gardée(s) telles quelles", count=kept)) if kept else "")
