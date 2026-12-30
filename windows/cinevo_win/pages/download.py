"""Télécharger : coller un lien, choisir vidéo ou son et la qualité, suivre la file d'attente.
Recherche en ligne : trouver une vidéo ou un morceau et le télécharger d'un clic."""

import re

from PySide6.QtCore import QSettings, QSize, Qt, QTimer
from PySide6.QtGui import QGuiApplication
from PySide6.QtWidgets import (QComboBox, QFrame, QHBoxLayout, QLabel, QLineEdit, QListWidget,
                               QListWidgetItem, QPlainTextEdit, QProgressBar, QPushButton, QTabWidget,
                               QVBoxLayout, QWidget)

from ..i18n import L
from ..util import FlowLayout, clock, icon_button, placeholder, rounded
from ..sites import SITES, badge
from .analysis import AnalysisCard
from .format import FormatChoice
from .recognize import RecognizeTab

LINK = re.compile(r"https?://[^\s<>\"']+")
QUALITIES = ["Meilleure", "4320p", "2160p", "1440p", "1080p", "720p", "480p", "360p"]


def quality_label(value):
    return L("Meilleure qualité") if value == "Meilleure" else value


class JobRow(QFrame):
    """Une ligne de la file : vignette, titre, progression et boutons."""

    def __init__(self, page, job):
        super().__init__()
        self.page = page
        self.job_id = job.get("id")
        self.setObjectName("card")
        layout = QHBoxLayout(self)
        layout.setContentsMargins(10, 8, 10, 8)
        self.thumb = QLabel()
        self.thumb.setFixedSize(96, 54)
        layout.addWidget(self.thumb)
        middle = QVBoxLayout()
        self.title = QLabel()
        self.title.setStyleSheet("font-weight:600;")
        self.detail = QLabel()
        self.detail.setObjectName("subtitle")
        self.bar = QProgressBar()
        self.bar.setRange(0, 1000)
        self.bar.setTextVisible(False)
        self.bar.setFixedHeight(6)
        middle.addWidget(self.title)
        middle.addWidget(self.detail)
        middle.addWidget(self.bar)
        layout.addLayout(middle, 1)
        self.pause_button = icon_button("pause", L("Pause"))
        self.retry_button = icon_button("refresh", L("Réessayer"))
        self.cancel_button = icon_button("close", L("Annuler"))
        self.open_button = icon_button("play", L("Lire"))
        self.start_button = QPushButton()
        self.start_button.setCursor(Qt.CursorShape.PointingHandCursor)
        self.start_button.clicked.connect(self._pause)
        for button in (self.open_button, self.start_button, self.pause_button, self.retry_button, self.cancel_button):
            layout.addWidget(button)
        self.pause_button.clicked.connect(self._pause)
        self.retry_button.clicked.connect(lambda: page.engine.job("retry", self.job_id, force=True))
        self.cancel_button.clicked.connect(lambda: page.engine.job("cancel", self.job_id))
        self.open_button.clicked.connect(lambda: page.window_.play_path(self.filepath))
        self.filepath = None
        self.status = ""
        self.update_job(job)

    def _pause(self):
        self.page.engine.job("resume" if self.status == "paused" else "pause", self.job_id)

    def update_job(self, job):
        self.status = job.get("status") or ""
        self.filepath = job.get("filepath")
        self.title.setText(job.get("title") or job.get("url") or "")
        parts = [job.get("platform_name") or "", job.get("label") or ""]
        if job.get("speed"):
            parts.append(str(job["speed"]))
        if job.get("eta"):
            parts.append(L("encore {time}", time=job["eta"]))
        if self.status == "failed" and job.get("message"):
            parts = [job["message"]]
        elif self.status == "paused" and job.get("message"):
            parts.append(L(job["message"]))
        self.detail.setText("  ·  ".join(p for p in parts if p))
        self.bar.setValue(int((job.get("fraction") or 0) * 1000))
        self.bar.setVisible(job.get("active") or self.status == "paused")
        self.pause_button.setVisible(bool(job.get("active")))
        self.start_button.setText(L("Reprendre") if job.get("fraction") else L("Démarrer"))
        self.start_button.setVisible(self.status == "paused")
        self.retry_button.setVisible(self.status in ("failed", "cancelled"))
        self.cancel_button.setVisible(bool(job.get("active")) or self.status == "paused")
        self.open_button.setVisible(self.status == "done" and bool(self.filepath))
        pixmap = self.page.window_.thumbnails.get(job.get("thumbnail") or "")
        self.thumb.setPixmap(rounded(pixmap, 96, 54, 8) if pixmap else placeholder(96, 54, job.get("media_type") == "audio"))


class DownloadPage(QWidget):
    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.engine = window.engine
        self.setObjectName("page")
        self.rows = {}
        self._request = 0
        layout = QVBoxLayout(self)
        layout.setContentsMargins(28, 22, 28, 16)
        title = QLabel(L("Télécharger"))
        title.setObjectName("title")
        layout.addWidget(title)
        tabs = self.tabs = QTabWidget()
        tabs.addTab(self._link_tab(), L("Lien"))
        tabs.addTab(self._search_tab(), L("Recherche en ligne"))
        tabs.addTab(self._batch_tab(), L("Plusieurs liens"))
        self.recognize = RecognizeTab(window, window.sounds)
        tabs.addTab(self.recognize, L("Reconnaître un morceau"))
        layout.addWidget(tabs, 1)
        self.engine.jobs_changed.connect(self.show_jobs)
        window.thumbnails.loaded.connect(lambda _u: self.show_jobs(self.engine.jobs))

    # -- lien -------------------------------------------------------------

    def _link_tab(self):
        page = QWidget()
        layout = QVBoxLayout(page)
        layout.setContentsMargins(0, 14, 0, 0)
        layout.setSpacing(12)

        hero = QFrame()
        hero.setObjectName("hero")
        box = QVBoxLayout(hero)
        box.setContentsMargins(20, 18, 20, 18)
        box.setSpacing(12)
        row = QHBoxLayout()
        row.setSpacing(10)
        self.link = QLineEdit()
        self.link.setPlaceholderText(L("Collez un lien (YouTube, TikTok, Facebook, Instagram, X…)"))
        self.link.setClearButtonEnabled(True)
        self.link.returnPressed.connect(self.analyze)
        paste = QPushButton(L("Coller"))
        paste.setMinimumHeight(44)
        paste.clicked.connect(self._paste)
        self.go = QPushButton(L("Analyser"))
        self.go.setObjectName("primary")
        self.go.setMinimumHeight(44)
        self.go.clicked.connect(self.analyze)
        row.addWidget(self.link, 1)
        row.addWidget(paste)
        row.addWidget(self.go)
        choose = QPushButton(L("Plus d'options"))
        choose.setMinimumHeight(44)
        choose.setToolTip(L("Choisir les épisodes, la qualité, la langue et les sous-titres"))
        choose.clicked.connect(self._choose)
        row.addWidget(choose)
        box.addLayout(row)
        # Visible avant même l'analyse : ce qui sera pris, vidéo ou son.
        self.format = FormatChoice()
        self.format.changed.connect(lambda: self.card.prefer(*self.format.value()))
        box.addWidget(self.format)
        sites = QWidget()
        flow = FlowLayout(sites, 8)
        for name, url, color in SITES:
            button = QPushButton(name)
            button.setObjectName("site")
            button.setIcon(badge(name, color))
            button.setIconSize(QSize(24, 24))
            button.setCursor(Qt.CursorShape.PointingHandCursor)
            button.setToolTip(L("Ouvrir {name} dans le Navigateur", name=name))
            button.clicked.connect(lambda _c=False, u=url: self.window_.open_site(u))
            flow.addWidget(button)
        box.addWidget(sites)
        self.info = QLabel("")
        self.info.setObjectName("subtitle")
        self.info.setWordWrap(True)
        self.info.hide()
        box.addWidget(self.info)
        layout.addWidget(hero)

        self.card = AnalysisCard(self.window_)
        self.card.hide()
        self.card.closed.connect(self._close_card)
        self.card.playlist.connect(lambda url: self.analyze(url=url, playlist=True))
        layout.addWidget(self.card, 3)

        header = QHBoxLayout()
        queue_title = QLabel(L("File d'attente"))
        queue_title.setObjectName("section")
        header.addWidget(queue_title)
        header.addStretch(1)
        # Ce qui attend a son bouton bien visible, avec le nombre.
        self.start_all = QPushButton()
        self.start_all.setObjectName("primary")
        self.start_all.setMinimumHeight(38)
        self.start_all.setCursor(Qt.CursorShape.PointingHandCursor)
        self.start_all.clicked.connect(self._start_all)
        header.addWidget(self.start_all)
        layout.addLayout(header)
        bar = QWidget()
        flow = FlowLayout(bar, 8)           # passe à la ligne au lieu de couper les textes
        self.filter = "all"
        self.filters = {}
        for key, label in (("all", L("Tout")), ("active", L("En cours")), ("paused", L("En pause")), ("done", L("Terminés")), ("failed", L("Échecs"))):
            button = QPushButton(label)
            button.setObjectName("chip")
            button.setCheckable(True)
            button.setChecked(key == "all")
            button.clicked.connect(lambda _c=False, k=key: self._set_filter(k))
            self.filters[key] = (button, label)
            flow.addWidget(button)
        self.actions_ = {}
        for text, action in ((L("Tout mettre en pause"), "pause_all"), (L("Effacer les terminés"), "clear_finished")):
            button = QPushButton(text)
            button.clicked.connect(lambda _c=False, a=action: self.engine.job(a))
            self.actions_[action] = button
            flow.addWidget(button)
        layout.addWidget(bar)
        self.queue = QListWidget()
        self.queue.setSpacing(4)
        self.queue.setMinimumHeight(110)
        self.empty = QLabel()
        self.empty.setObjectName("subtitle")
        self.empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
        layout.addWidget(self.empty, 2)
        layout.addWidget(self.queue, 2)
        self._paint_queue()
        return page

    def _paste(self):
        text = QGuiApplication.clipboard().text().strip()
        if text:
            self.link.setText(text)
            self.analyze()

    def _choose(self):
        links = LINK.findall(self.link.text())
        if links:
            from .chooser import ChooserDialog
            ChooserDialog(self.window_, links[0]).open()

    def set_link(self, url):
        self.link.setText(url)

    def _say(self, text):
        self.info.setText(text)
        self.info.setVisible(bool(text))

    def _close_card(self):
        self._request += 1
        self.card.hide()
        self.link.clear()
        self._say("")

    def analyze(self, _checked=False, url=None, playlist=False):
        text = url or self.link.text().strip()
        if not text:
            return
        links = LINK.findall(text)
        if len(links) > 1:
            # Plusieurs liens collés d'un coup : ils partent tous, comme dans « Plusieurs liens ».
            self.start_download()
            return
        url = links[0] if links else text
        self._request += 1
        request = self._request
        self.card.hide()
        self.go.setEnabled(False)
        self._say(L("Analyse du lien…"))

        def done(result):
            if request != self._request:
                return          # un autre lien a été demandé entre-temps
            self.go.setEnabled(True)
            info = result.get("info")
            if not info:
                self._say(result.get("error_message") or result.get("error") or L("Analyse impossible."))
                return
            self._say("")
            self.card.show_info(info)
            self.card.show()
        self.engine.call_async("analyze", done, url=url, playlist=playlist)

    def start_download(self):
        """Tout de suite, avec les réglages par défaut."""
        text = self.link.text().strip()
        if not text:
            return
        media, quality = self.format.value()
        self.engine.download_text(text, media, quality)
        self._close_card()
        self.window_.toast(L("Ajouté à la file d'attente."))

    # -- file d'attente ---------------------------------------------------

    @staticmethod
    def _group(status):
        if status in ("done", "skipped"):
            return "done"
        if status == "paused":
            return "paused"
        return "failed" if status in ("failed", "cancelled") else "active"

    def _start_all(self):
        self.start_all.setEnabled(False)        # des centaines d'éléments : un seul clic suffit
        self.engine.job("resume_all")
        QTimer.singleShot(1500, lambda: self.start_all.setEnabled(True))

    def _set_filter(self, key):
        self.filter = key
        self._paint_queue()

    def _paint_queue(self):
        counts = {"all": len(self.rows), "active": 0, "paused": 0, "done": 0, "failed": 0}
        shown = 0
        for item, row in self.rows.values():
            group = self._group(row.status)
            counts[group] += 1
            visible = self.filter in ("all", group)
            item.setHidden(not visible)
            shown += visible
        for key, (button, label) in self.filters.items():
            button.setText(f"{label}  {counts[key]}" if counts[key] else label)
            button.setChecked(key == self.filter)
        waiting = counts["paused"]
        self.start_all.setText(L("Démarrer") if waiting == 1 else L("Tout démarrer ({n})", n=waiting))
        self.start_all.setVisible(waiting > 0)
        self.actions_["pause_all"].setVisible(counts["active"] > 0)
        self.actions_["clear_finished"].setVisible(counts["done"] + counts["failed"] > 0)
        self.empty.setText(L("Rien dans cette catégorie.") if self.rows
                           else L("Aucun téléchargement pour le moment. Collez un lien ci-dessus."))
        self.empty.setVisible(not shown)
        self.queue.setVisible(bool(shown))

    def show_jobs(self, jobs):
        seen = set()
        for job in jobs:
            ident = job.get("id")
            seen.add(ident)
            if ident in self.rows:
                self.rows[ident][1].update_job(job)
                continue
            row = JobRow(self, job)
            item = QListWidgetItem()
            item.setSizeHint(row.sizeHint() + QSize(0, 12))      # la marge de la liste ne rogne plus la vignette
            self.queue.insertItem(0, item)
            self.queue.setItemWidget(item, row)
            self.rows[ident] = (item, row)
        for ident in list(self.rows):
            if ident not in seen:
                item, _row = self.rows.pop(ident)
                self.queue.takeItem(self.queue.row(item))
        self._paint_queue()

    # -- recherche --------------------------------------------------------

    def _search_tab(self):
        page = QWidget()
        layout = QVBoxLayout(page)
        layout.setContentsMargins(0, 14, 0, 0)
        row = QHBoxLayout()
        self.query = QLineEdit()
        self.query.setPlaceholderText(L("Rechercher une vidéo ou un morceau"))
        self.query.returnPressed.connect(self.search)
        go = QPushButton(L("Rechercher"))
        go.setObjectName("primary")
        go.clicked.connect(self.search)
        row.addWidget(self.query, 1)
        row.addWidget(go)
        layout.addLayout(row)
        self.search_status = QLabel("")
        self.search_status.setObjectName("subtitle")
        layout.addWidget(self.search_status)
        self.results = QListWidget()
        self.results.setSpacing(4)
        layout.addWidget(self.results, 1)
        return page

    def search_for(self, text):
        """Ouvre « Recherche en ligne » sur ce titre."""
        self.tabs.setCurrentIndex(1)
        self.query.setText(text)
        self.search()

    def search(self):
        text = self.query.text().strip()
        if not text:
            return
        self.search_status.setText(L("Recherche…"))
        self.results.clear()

        def done(result):
            items = result.get("results") or []
            self.search_status.setText(L("{count} résultats", count=len(items)) if items else L("Aucun résultat"))
            for entry in items:
                self._result_row(entry)
        self.engine.call_async("search", done, query=text, limit=25)

    def _result_row(self, entry):
        card = QFrame()
        card.setObjectName("card")
        layout = QHBoxLayout(card)
        layout.setContentsMargins(10, 8, 10, 8)
        thumb = QLabel()
        thumb.setFixedSize(112, 63)
        pixmap = self.window_.thumbnails.get(entry.get("thumbnail") or "")
        thumb.setPixmap(rounded(pixmap, 112, 63, 8) if pixmap else placeholder(112, 63))
        layout.addWidget(thumb)
        text = QVBoxLayout()
        title = QLabel(entry.get("title") or "")
        title.setStyleSheet("font-weight:600;")
        title.setWordWrap(True)
        detail = QLabel("  ·  ".join(p for p in (entry.get("uploader") or "",
                                                 clock(entry["duration"]) if entry.get("duration") else "") if p))
        detail.setObjectName("subtitle")
        text.addWidget(title)
        text.addWidget(detail)
        layout.addLayout(text, 1)
        url = entry.get("url") or ""
        for label, media in ((L("Vidéo"), "video"), (L("Son"), "audio")):
            button = QPushButton(label)
            if media == "video":
                button.setObjectName("primary")
            button.clicked.connect(lambda _c=False, m=media, u=url, t=entry.get("title"): self._download_result(u, m))
            layout.addWidget(button)
        item = QListWidgetItem()
        item.setSizeHint(card.sizeHint())
        self.results.addItem(item)
        self.results.setItemWidget(item, card)

    def _download_result(self, url, media):
        quality = QSettings().value("defaultQuality", "1080p") if media == "video" else None
        self.engine.download(url, media, quality)
        self.window_.toast(L("Ajouté à la file d'attente."))

    # -- plusieurs liens --------------------------------------------------

    def _batch_tab(self):
        page = QWidget()
        layout = QVBoxLayout(page)
        layout.setContentsMargins(0, 14, 0, 0)
        hint = QLabel(L("Collez plusieurs liens (un par ligne, ou un texte qui en contient) : ils partent tous dans la file."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        layout.addWidget(hint)
        self.batch = QPlainTextEdit()
        layout.addWidget(self.batch, 1)
        row = QHBoxLayout()
        self.batch_media = QComboBox()
        self.batch_media.addItem(L("Vidéo"), "video")
        self.batch_media.addItem(L("Son"), "audio")
        go = QPushButton(L("Tout télécharger"))
        go.setObjectName("primary")
        go.clicked.connect(self._batch_go)
        row.addWidget(self.batch_media)
        row.addStretch(1)
        row.addWidget(go)
        layout.addLayout(row)
        return page

    def _batch_go(self):
        text = self.batch.toPlainText().strip()
        if not text:
            return
        media = self.batch_media.currentData()
        quality = QSettings().value("defaultQuality", "1080p") if media == "video" else None

        def done(result):
            self.window_.toast(L("{count} lien(s) ajouté(s) à la file.", count=result.get("count", 0)))
        self.engine.call_async("import_text", done, text=text, media_type=media, quality=quality)
        self.batch.clear()
