"""Fenêtre de téléchargement : épisodes à gauche, codec, résolution (débit et taille), langue et sous-titres à droite.
On lance tout de suite, on ajoute à la liste, on programme une heure, ou on suit les nouveaux épisodes."""

import datetime
import time

from PySide6.QtCore import QDateTime, QSettings, Qt
from PySide6.QtWidgets import (QCheckBox, QComboBox, QDateTimeEdit, QDialog, QHBoxLayout, QLabel, QLineEdit, QListWidget, QListWidgetItem,
                               QProgressBar, QPushButton, QRadioButton, QScrollArea, QFrame, QStackedWidget, QTreeWidget, QTreeWidgetItem,
                               QVBoxLayout, QWidget)

from .. import series
from ..i18n import L
from ..util import clock, placeholder, rounded, size

CODECS = (("h264", "H.264"), ("h265", "H.265"), ("av1", "AV1"))
LANGUAGES = {"fr": "Français", "en": "English", "es": "Español", "de": "Deutsch", "ru": "Русский", "it": "Italiano", "pt": "Português", "ar": "العربية",
             "ja": "日本語", "ko": "한국어", "zh": "中文", "tr": "Türkçe", "nl": "Nederlands", "pl": "Polski", "hi": "हिन्दी"}
EVERY = (6, 24, 24 * 7)
BATCH = 500


def language_name(code):
    base = code.split("-")[0].lower()
    return LANGUAGES.get(base, code) + (f" ({code})" if "-" in code and not code.endswith("-orig") else "")


def grouped(entries):
    """[(saison ou None, [(numéro, élément)])] : d'après le site, sinon d'après le titre."""
    found = {}
    for number, entry in enumerate(entries, 1):
        season = entry.get("season")
        if season is None:
            parsed = series.parse((entry.get("title") or "") + ".mp4")
            season = parsed[1] if parsed else None
        found.setdefault(season, []).append((number, entry))
    if len(found) == 1:
        return [(None, next(iter(found.values())))]
    return sorted(found.items(), key=lambda item: (item[0] is None, item[0] or 0))


class ChooserDialog(QDialog):
    def __init__(self, window, url, playlist=False):
        super().__init__(window)
        self.window_, self.engine, self.url = window, window.engine, url
        self.info, self.detail, self._request, self._filling = None, None, 0, False
        self.setWindowTitle(L("Télécharger"))
        self.resize(980, 680)
        outer = QVBoxLayout(self)
        outer.setContentsMargins(20, 18, 20, 18)
        self.stack = QStackedWidget()
        outer.addWidget(self.stack)

        waiting = QWidget()
        box = QVBoxLayout(waiting)
        box.addStretch(1)
        self.wait_text = QLabel(L("Analyse du lien…"))
        self.wait_text.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.wait_text.setWordWrap(True)
        self.wait_text.setTextFormat(Qt.TextFormat.PlainText)
        self.wait_text.setStyleSheet("font-size:16px; font-weight:600;")
        self.wait_bar = QProgressBar()
        self.wait_bar.setRange(0, 0)
        self.wait_bar.setFixedHeight(4)
        self.wait_bar.setTextVisible(False)
        cancel = QPushButton(L("Annuler"))
        cancel.clicked.connect(self.reject)
        box.addWidget(self.wait_text)
        box.addWidget(self.wait_bar)
        box.addWidget(cancel, 0, Qt.AlignmentFlag.AlignCenter)
        box.addStretch(1)
        self.stack.addWidget(waiting)
        self.stack.addWidget(self._page())
        window.thumbnails.loaded.connect(self._thumb)
        self.finished.connect(lambda _code: window.thumbnails.loaded.disconnect(self._thumb))
        self.engine.call_async("analyze", self._analyzed, url=url, playlist=playlist, details=True)

    # -- mise en page -----------------------------------------------------

    def _page(self):
        page = QWidget()
        whole = QVBoxLayout(page)
        whole.setContentsMargins(0, 0, 0, 0)
        whole.setSpacing(14)
        body = QHBoxLayout()
        body.setSpacing(20)

        left = QVBoxLayout()
        head = QHBoxLayout()
        self.picture = QLabel()
        self.picture.setFixedSize(144, 81)
        names = QVBoxLayout()
        self.name, self.count = QLabel(), QLabel()
        for label in (self.name, self.count):
            label.setTextFormat(Qt.TextFormat.PlainText)
            label.setWordWrap(True)
        self.name.setStyleSheet("font-size:16px; font-weight:700;")
        self.count.setObjectName("subtitle")
        names.addWidget(self.name)
        names.addWidget(self.count)
        names.addStretch(1)
        head.addWidget(self.picture, 0, Qt.AlignmentFlag.AlignTop)
        head.addLayout(names, 1)
        left.addLayout(head)
        self.filter = QLineEdit()
        self.filter.setPlaceholderText(L("Filtrer la liste"))
        self.filter.setClearButtonEnabled(True)
        self.filter.textChanged.connect(self._filter)
        left.addWidget(self.filter)
        self.tree = QTreeWidget()
        self.tree.setHeaderHidden(True)
        self.tree.setColumnCount(2)
        self.tree.setUniformRowHeights(True)
        self.tree.itemChanged.connect(lambda _i, _c: self._paint())
        left.addWidget(self.tree, 1)
        self.left_gap = QWidget()
        left.addWidget(self.left_gap, 1)
        body.addLayout(left, 5)

        area = QScrollArea()
        area.setWidgetResizable(True)
        area.setFrameShape(QFrame.Shape.NoFrame)
        area.setMinimumWidth(430)
        area.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        side = QWidget()
        right = QVBoxLayout(side)
        right.setContentsMargins(0, 0, 8, 0)
        right.setSpacing(8)
        area.setWidget(side)

        def title(text):
            label = QLabel(text)
            label.setStyleSheet("font-weight:600; margin-top:6px;")
            right.addWidget(label)
            return label
        kinds = QHBoxLayout()
        self.video, self.audio = QRadioButton(L("Vidéo")), QRadioButton(L("Son seul"))
        self.video.setChecked(True)
        kinds.addWidget(self.video)
        kinds.addWidget(self.audio)
        kinds.addStretch(1)
        title(L("Format"))
        right.addLayout(kinds)
        self.video.toggled.connect(self._paint)
        self.codec_title = title(L("Codec vidéo"))
        self.codec_box = QWidget()
        row = QHBoxLayout(self.codec_box)
        row.setContentsMargins(0, 0, 0, 0)
        self.codecs = {}
        for key, name in CODECS:
            button = QRadioButton(name)
            button.toggled.connect(lambda on: on and self._fill_streams())
            row.addWidget(button)
            self.codecs[key] = button
        row.addStretch(1)
        right.addWidget(self.codec_box)
        self.streams_title = title(L("Résolution"))
        self.streams = QComboBox()
        right.addWidget(self.streams)
        # Sur une connexion limitée avec un plafond : ce qui reste, et la résolution conseillée.
        self.budget = QLabel()
        self.budget.setObjectName("subtitle")
        self.budget.setWordWrap(True)
        self.budget.linkActivated.connect(self._take_advice)
        self.budget.hide()
        right.addWidget(self.budget)
        self.streams.currentIndexChanged.connect(self._paint_budget)
        self.language_title = title(L("Langue du son"))
        self.language = QComboBox()
        right.addWidget(self.language)
        self.subtitles_title = title(L("Sous-titres"))
        self.subtitles = QListWidget()
        self.subtitles.setMaximumHeight(120)
        right.addWidget(self.subtitles)
        self.hint = QLabel()
        self.hint.setObjectName("subtitle")
        self.hint.setWordWrap(True)
        right.addWidget(self.hint)
        self.when_title = title(L("Quand"))
        when = QHBoxLayout()
        self.at_time = QCheckBox(L("Lancer à"))
        self.at = QDateTimeEdit(QDateTime.currentDateTime().addSecs(3600))
        self.at.setCalendarPopup(True)
        self.at.setDisplayFormat("dd/MM/yyyy HH:mm")
        self.at.setMinimumWidth(150)
        self.at.setMinimumDateTime(QDateTime.currentDateTime())
        self.at.setEnabled(False)
        self.at_time.toggled.connect(self.at.setEnabled)
        self.at_time.toggled.connect(self._paint)
        when.addWidget(self.at_time)
        when.addWidget(self.at, 1)
        right.addLayout(when)
        self.follow = QCheckBox(L("Télécharger automatiquement les nouveaux épisodes"))
        self.every = QComboBox()
        for hours, text in zip(EVERY, (L("Toutes les 6 heures"), L("Chaque jour"), L("Chaque semaine"))):
            self.every.addItem(text, hours)
        self.every.setCurrentIndex(1)
        self.every.setEnabled(False)
        self.follow.toggled.connect(self.every.setEnabled)
        self.follow.toggled.connect(self._paint)
        right.addWidget(self.follow)
        right.addWidget(self.every)
        right.addStretch(1)
        body.addWidget(area, 4)
        whole.addLayout(body, 1)

        foot = QHBoxLayout()
        self.whole = QPushButton(L("Voir toute la playlist"))
        self.whole.clicked.connect(self._open_playlist)
        foot.addWidget(self.whole)
        foot.addStretch(1)
        cancel = QPushButton(L("Annuler"))
        cancel.clicked.connect(self.reject)
        self.add = QPushButton(L("Ajouter à la liste"))
        self.add.setToolTip(L("Mis en attente dans la file : vous lancez quand vous voulez."))
        self.add.clicked.connect(lambda: self._go(paused=True))
        self.go = QPushButton(L("Télécharger maintenant"))
        self.go.setObjectName("primary")
        self.go.clicked.connect(lambda: self._go())
        for button in (cancel, self.add, self.go):
            button.setMinimumHeight(40)
            foot.addWidget(button)
        whole.addLayout(foot)
        return page

    # -- contenu ----------------------------------------------------------

    def _analyzed(self, result):
        info = result.get("info")
        if not info:
            self.wait_bar.hide()
            self.wait_text.setText(result.get("error_message") or result.get("error") or L("Analyse impossible."))
            return
        self.info = info
        self.stack.setCurrentIndex(1)
        listing = info.get("kind") == "playlist"
        self.name.setText(info.get("title") or "")
        self._thumb(info.get("thumbnail"))
        self.tree.setVisible(listing)
        self.filter.setVisible(listing)
        self.left_gap.setVisible(not listing)
        self.follow.setVisible(listing)
        self.every.setVisible(listing)
        self.whole.setVisible(bool(info.get("playlist_url")))
        if listing:
            self._fill_tree(info.get("entries") or [])
            first = next(iter(info.get("entries") or []), None)
            self._show_detail({})
            if first:                   # les flux proposés sont ceux du premier élément
                self.hint.setText(L("Lecture des qualités du premier élément…"))
                self.engine.call_async("analyze", lambda r: self._show_detail(r.get("info") or {}, True), url=first["url"], details=True)
        else:
            parts = [info.get("platform_name") or "", info.get("uploader") or "", clock(info["duration"]) if info.get("duration") else ""]
            self.count.setText("  ·  ".join(p for p in parts if p))
            self._show_detail(info)
        self._paint()

    def _thumb(self, url):
        if self.info and url and url == self.info.get("thumbnail"):
            pixmap = self.window_.thumbnails.get(url)
            self.picture.setPixmap(rounded(pixmap, 144, 81, 10) if pixmap else placeholder(144, 81))
        elif self.info and not self.info.get("thumbnail"):
            self.picture.setPixmap(placeholder(144, 81))

    def _fill_tree(self, entries):
        self._filling = True
        self.tree.clear()
        groups = grouped(entries)
        for season, items in groups:
            parent = self.tree.invisibleRootItem()
            if len(groups) > 1:
                parent = QTreeWidgetItem(self.tree, [L("Saison {n}", n=season) if season is not None else L("Autres"), str(len(items))])
                parent.setFlags(parent.flags() | Qt.ItemFlag.ItemIsUserCheckable | Qt.ItemFlag.ItemIsAutoTristate)
            for number, entry in items:
                row = QTreeWidgetItem(parent, [f"{number}.  {entry.get('title') or entry['url']}", clock(entry["duration"]) if entry.get("duration") else ""])
                row.setFlags((row.flags() | Qt.ItemFlag.ItemIsUserCheckable) & ~Qt.ItemFlag.ItemIsSelectable)
                row.setCheckState(0, Qt.CheckState.Checked)
                row.setData(0, Qt.ItemDataRole.UserRole, entry)
            if len(groups) > 1:
                parent.setExpanded(len(groups) <= 3)
        self.tree.setColumnWidth(0, 330)
        self._filling = False

    def _rows(self):
        root = self.tree.invisibleRootItem()
        for i in range(root.childCount()):
            item = root.child(i)
            if item.data(0, Qt.ItemDataRole.UserRole):
                yield item
            for k in range(item.childCount()):
                yield item.child(k)

    def _filter(self, text):
        wanted = text.lower().strip()
        for row in self._rows():
            row.setHidden(wanted not in row.text(0).lower())

    def _checked(self):
        return [row.data(0, Qt.ItemDataRole.UserRole) for row in self._rows() if row.checkState(0) == Qt.CheckState.Checked]

    def _show_detail(self, info, sample=False):
        self.detail = info
        found = info.get("streams") or []
        known = [key for key, _n in CODECS if any(s["codec"] == key for s in found)]
        for key, button in self.codecs.items():
            button.setVisible(key in known)
        self.codec_title.setVisible(bool(known))
        self.codec_box.setVisible(bool(known))
        saved = QSettings().value("chooserCodec", "h264")
        chosen = saved if saved in known else known[0] if known else None
        if chosen:
            self.codecs[chosen].setChecked(True)
        self._fill_streams()
        self.language.clear()
        self.language.addItem(L("Voix d'origine"), None)
        offered = info.get("voices") or info.get("audio_languages") or []
        for code in offered:
            self.language.addItem(language_name(code), code)
        self.language.setToolTip(L("Si le site n'a pas cette voix pour cette vidéo, la voix d'origine est gardée."))
        several = bool(info.get("voices")) or len(offered) > 1
        self.language.setVisible(several)
        self.language_title.setVisible(several)
        self.subtitles.clear()
        remembered = QSettings().value("chooserSubtitles", []) or []
        remembered = [remembered] if isinstance(remembered, str) else remembered
        for item in info.get("subtitles") or []:
            row = QListWidgetItem((item.get("name") or language_name(item["code"])) + ("  ·  " + L("automatiques") if item.get("auto") else ""))
            row.setFlags(Qt.ItemFlag.ItemIsEnabled | Qt.ItemFlag.ItemIsUserCheckable)
            row.setCheckState(Qt.CheckState.Checked if item["code"] in remembered else Qt.CheckState.Unchecked)
            row.setData(Qt.ItemDataRole.UserRole, item["code"])
            self.subtitles.addItem(row)
        self.subtitles.setVisible(bool(self.subtitles.count()))
        self.subtitles_title.setVisible(bool(self.subtitles.count()))
        self.hint.setText(L("Réglages lus sur le premier élément : pour les autres, Cinevo prend le plus proche.") if sample and info else
                          L("Les sous-titres sont rangés à côté de la vidéo et s'affichent tout seuls dans le lecteur.") if self.subtitles.count() else "")
        self._paint()

    def _codec(self):
        return next((key for key, button in self.codecs.items() if button.isChecked() and not button.isHidden()), None)

    def _fill_streams(self):
        self.streams.clear()
        streams = [s for s in (self.detail or {}).get("streams") or [] if s["codec"] == self._codec()]
        for s in streams:
            parts = [f"{s['height']}p", f"{s['kbps']} kbps" if s["kbps"] else "", size(s["size"]) if s["size"] else ""]
            self.streams.addItem("  ·  ".join(p for p in parts if p), (s["id"], s["height"]))
        if not streams:
            for quality in (self.info or {}).get("qualities") or ["Meilleure", "2160p", "1440p", "1080p", "720p", "480p"]:
                self.streams.addItem(L("Meilleure qualité") if quality == "Meilleure" else quality, (None, quality))
        wanted = str(QSettings().value("defaultQuality", "1080p")).rstrip("p")
        for index, s in enumerate(streams):
            if wanted.isdigit() and s["height"] <= int(wanted) + 20:
                self.streams.setCurrentIndex(index)
                break

    def _paint(self, *_args):
        if self._filling or not self.info:
            return
        video = self.video.isChecked()
        for widget in (self.codec_box, self.streams, self.subtitles):
            widget.setEnabled(video)
        self._paint_budget()
        ready = True
        if self.info.get("kind") == "playlist":
            chosen, entries = self._checked(), self.info.get("entries") or []
            length = sum(float(e.get("duration") or 0) for e in chosen)
            self.count.setText(L("{n} sur {m} sélectionnés", n=len(chosen), m=len(entries)) + (f"  ·  {clock(length)}" if length else ""))
            # Suivre sans rien télécharger aujourd'hui est permis.
            ready = bool(chosen) or self.follow.isChecked()
        self.go.setEnabled(ready)
        self.add.setEnabled(ready and not self.at_time.isChecked())
        self.go.setText(L("Programmer") if self.at_time.isChecked() else L("Télécharger maintenant"))

    def _streams_shown(self):
        return [s for s in (self.detail or {}).get("streams") or [] if s["codec"] == self._codec()]

    def _paint_budget(self, *_args):
        detail, streams, index = self.detail or {}, self._streams_shown(), self.streams.currentIndex()
        left = detail.get("left")
        weight = (detail.get("sizes") or {}).get("audio") if self.audio.isChecked() else streams[index]["size"] if 0 <= index < len(streams) else 0
        self.budget.setVisible(left is not None and bool(weight))
        if left is None or not weight:
            return
        text = L("Environ {size} · il reste {left} ce mois-ci", size=size(weight), left=size(left) if left else "0")
        if weight > left:
            text += "<br>" + L("Plus que ce qui reste : la file s'arrêtera au plafond.")
        advice = self._advice(streams, left)
        if not self.audio.isChecked() and advice is not None and advice != index and streams[advice]["size"] < weight:
            text += f'<br><a href="{advice}">' + L("Qualité conseillée : {quality}", quality=f"{streams[advice]['height']}p") + "</a>"
        self.budget.setText(text)

    @staticmethod
    def _advice(streams, left):
        from faxel.core import budget
        return budget.advise([(i, s["size"]) for i, s in enumerate(streams)], left)

    def _take_advice(self, index):
        self.streams.setCurrentIndex(int(index))

    def _open_playlist(self):
        self.accept()
        ChooserDialog(self.window_, self.info["playlist_url"], True).open()

    # -- départ -----------------------------------------------------------

    def choices(self):
        """(vidéo ou son, qualité, options du moteur)"""
        if self.audio.isChecked():
            return "audio", None, {"audio": self.language.currentData()} if self.language.currentData() else {}
        ident, height = self.streams.currentData() or (None, "Meilleure")
        quality = f"{height}p" if isinstance(height, int) else height
        subtitles = [self.subtitles.item(i).data(Qt.ItemDataRole.UserRole) for i in range(self.subtitles.count())
                     if self.subtitles.item(i).checkState() == Qt.CheckState.Checked]
        options = {"codec": self._codec(), "audio": self.language.currentData(), "subtitles": subtitles}
        if self.info.get("kind") != "playlist":
            options["stream"] = ident
        if self._codec():
            QSettings().setValue("chooserCodec", self._codec())
        if self.subtitles.count():
            QSettings().setValue("chooserSubtitles", subtitles)
        return "video", quality, {key: value for key, value in options.items() if value}

    def _go(self, paused=False):
        media, quality, options = self.choices()
        listing = self.info.get("kind") == "playlist"
        chosen = self._checked() if listing else [{"url": self.info["url"], "title": self.info.get("title")}]
        items = [{"url": e["url"], "title": e.get("title")} for e in chosen]
        common = {"media_type": media, "quality": quality, "options": options}
        if listing and self.follow.isChecked():
            self.engine.call_async("follow", None, do="follow", url=self.info["url"], title=self.info.get("title"), every=self.every.currentData(),
                                   known=[e["url"] for e in self.info.get("entries") or []], **common)
        if self.at_time.isChecked() and items:
            moment = self.at.dateTime().toSecsSinceEpoch()
            self.engine.call_async("follow", None, do="later", items=items, title=self.info.get("title"), at=max(time.time(), moment), **common)
            self.window_.toast(L("Programmé pour le {date}.", date=datetime.datetime.fromtimestamp(moment).strftime("%d/%m · %H:%M")))
        elif items:
            for start in range(0, len(items), BATCH):
                self.engine.call_async("import", None, items=items[start:start + BATCH], paused=paused, **common)
            self.window_.toast(L("Ajouté à la file d'attente."))
        else:
            self.window_.toast(L("Suivi activé : les prochains épisodes arriveront tout seuls."))
        self.accept()


class PlannedPage(QWidget):
    """« Programmé » : séries et chaînes suivies, téléchargements à une heure choisie."""

    def __init__(self, window):
        super().__init__()
        self.window_, self.engine = window, window.engine
        self.setObjectName("page")
        layout = QVBoxLayout(self)
        layout.setContentsMargins(28, 22, 28, 20)
        layout.setSpacing(12)
        title = QLabel(L("Programmé"))
        title.setObjectName("title")
        layout.addWidget(title)
        text = QLabel(L("Cinevo télécharge tout seul les nouveaux épisodes des séries, chaînes et playlists suivies, et lance vos téléchargements "
                        "à l'heure choisie. Cinevo doit être ouvert ; ce qui était prévu entre-temps part à la prochaine ouverture."))
        text.setObjectName("subtitle")
        text.setWordWrap(True)
        layout.addWidget(text)
        row = QHBoxLayout()
        self.link = QLineEdit()
        self.link.setPlaceholderText(L("Collez le lien d'une série, d'une chaîne ou d'une playlist"))
        self.link.returnPressed.connect(self._open)
        go = QPushButton(L("Suivre ou programmer"))
        go.setObjectName("primary")
        go.setMinimumHeight(42)
        go.clicked.connect(self._open)
        row.addWidget(self.link, 1)
        row.addWidget(go)
        layout.addLayout(row)
        area = QScrollArea()
        area.setWidgetResizable(True)
        area.setFrameShape(QFrame.Shape.NoFrame)
        self.body = QWidget()
        self.rows = QVBoxLayout(self.body)
        self.rows.setContentsMargins(0, 6, 0, 0)
        area.setWidget(self.body)
        layout.addWidget(area, 1)
        self.show_items([])

    def showEvent(self, event):
        super().showEvent(event)
        self._do("list")

    def _open(self):
        url = self.link.text().strip()
        if url:
            self.link.clear()
            dialog = ChooserDialog(self.window_, url, True)
            dialog.finished.connect(lambda _c: self._do("list"))
            dialog.open()

    def _do(self, action, **values):
        def done(result):
            self.show_items(result.get("items") or [])
            for item in result.get("started") or []:
                self.window_.toast(L("{title} : {n} nouveau(x)", title=item["title"][:60], n=item["count"]) if item["count"] else L("Rien de nouveau pour l'instant."))
        self.engine.call_async("follow", done, do=action, **values)

    def show_items(self, items):
        while self.rows.count():
            widget = self.rows.takeAt(0).widget()
            if widget:
                widget.hide()
                widget.deleteLater()
        if not items:
            empty = QLabel(L("Rien de programmé."))
            empty.setObjectName("subtitle")
            empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
            empty.setMinimumHeight(140)
            self.rows.addWidget(empty)
        for item in items:
            self.rows.addWidget(self._card(item))
        self.rows.addStretch(1)

    def _card(self, item):
        card = QFrame()
        card.setObjectName("card")
        row = QHBoxLayout(card)
        row.setContentsMargins(16, 12, 12, 12)
        follow = item["kind"] == "follow"
        when = datetime.datetime.fromtimestamp(item.get("next") or 0).strftime("%d/%m · %H:%M")
        if follow:
            every = {6: L("Toutes les 6 heures"), 24: L("Chaque jour"), 168: L("Chaque semaine")}.get(item.get("every"), "")
            state = L("En pause") if item.get("paused") else L("Prochaine vérification : {date}", date=when)
            text = "  ·  ".join(p for p in (every, state, L("{n} téléchargé(s)", n=item.get("added") or 0)) if p)
        else:
            text = L("{n} élément(s), le {date}", n=item.get("count") or 1, date=when)
        names = QVBoxLayout()
        for value, style in ((item.get("title") or item.get("url"), "font-weight:700; font-size:15px;"), (text, ""), (item.get("error") or "", "color:#F59E0B;")):
            if value:
                label = QLabel(value)
                label.setTextFormat(Qt.TextFormat.PlainText)
                label.setWordWrap(True)
                label.setStyleSheet(style)
                if not style:
                    label.setObjectName("subtitle")
                names.addWidget(label)
        row.addLayout(names, 1)

        def button(name, action, **values):
            push = QPushButton(name)
            push.clicked.connect(lambda _c=False: self._do(action, id=item["id"], **values))
            row.addWidget(push)
        button(L("Vérifier maintenant") if follow else L("Lancer maintenant"), "tick")
        if follow:
            button(L("Reprendre") if item.get("paused") else L("Pause"), "pause", on=not item.get("paused"))
        button(L("Supprimer"), "remove")
        return card
