"""Télécharger : coller un lien, choisir vidéo ou son et la qualité, suivre la file d'attente.
Recherche en ligne : trouver une vidéo ou un morceau et le télécharger d'un clic."""

from PySide6.QtCore import QSettings, Qt
from PySide6.QtGui import QGuiApplication
from PySide6.QtWidgets import (QComboBox, QFrame, QHBoxLayout, QLabel, QLineEdit, QListWidget,
                               QListWidgetItem, QPlainTextEdit, QProgressBar, QPushButton, QTabWidget,
                               QVBoxLayout, QWidget)

from ..i18n import L
from ..util import clock, icon_button, placeholder, rounded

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
        for button in (self.open_button, self.pause_button, self.retry_button, self.cancel_button):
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
        self.detail.setText("  ·  ".join(p for p in parts if p))
        self.bar.setValue(int((job.get("fraction") or 0) * 1000))
        self.bar.setVisible(job.get("active") or self.status == "paused")
        self.pause_button.setVisible(job.get("active") or self.status == "paused")
        self.pause_button.setText("\uE768" if self.status == "paused" else "\uE769")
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
        self.analysis = None
        layout = QVBoxLayout(self)
        layout.setContentsMargins(28, 22, 28, 16)
        title = QLabel(L("Télécharger"))
        title.setObjectName("title")
        layout.addWidget(title)
        tabs = QTabWidget()
        tabs.addTab(self._link_tab(), L("Lien"))
        tabs.addTab(self._search_tab(), L("Recherche en ligne"))
        tabs.addTab(self._batch_tab(), L("Plusieurs liens"))
        layout.addWidget(tabs, 1)
        self.engine.jobs_changed.connect(self.show_jobs)
        window.thumbnails.loaded.connect(lambda _u: self.show_jobs(self.engine.jobs))

    # -- lien -------------------------------------------------------------

    def _choices(self):
        row = QHBoxLayout()
        self.media = QComboBox()
        self.media.addItem(L("Vidéo"), "video")
        self.media.addItem(L("Son"), "audio")
        self.media.setCurrentIndex(1 if QSettings().value("defaultMedia", "video") == "audio" else 0)
        self.quality = QComboBox()
        for value in QUALITIES:
            self.quality.addItem(quality_label(value), value)
        saved = QSettings().value("defaultQuality", "1080p")
        self.quality.setCurrentIndex(max(0, QUALITIES.index(saved) if saved in QUALITIES else 4))
        self.media.currentIndexChanged.connect(lambda _i: self.quality.setEnabled(self.media.currentData() == "video"))
        row.addWidget(QLabel(L("Type")))
        row.addWidget(self.media)
        row.addWidget(QLabel(L("Qualité")))
        row.addWidget(self.quality)
        row.addStretch(1)
        return row

    def _link_tab(self):
        page = QWidget()
        layout = QVBoxLayout(page)
        layout.setContentsMargins(0, 14, 0, 0)
        row = QHBoxLayout()
        self.link = QLineEdit()
        self.link.setPlaceholderText(L("Collez un lien (YouTube, TikTok, Facebook, Instagram, X…)"))
        self.link.returnPressed.connect(self.start_download)
        paste = QPushButton(L("Coller"))
        paste.clicked.connect(self._paste)
        analyze = QPushButton(L("Analyser"))
        analyze.clicked.connect(self.analyze)
        go = QPushButton(L("Télécharger"))
        go.setObjectName("primary")
        go.clicked.connect(self.start_download)
        row.addWidget(self.link, 1)
        row.addWidget(paste)
        row.addWidget(analyze)
        row.addWidget(go)
        layout.addLayout(row)
        layout.addLayout(self._choices())
        self.info = QLabel("")
        self.info.setObjectName("subtitle")
        self.info.setWordWrap(True)
        layout.addWidget(self.info)
        header = QHBoxLayout()
        queue_title = QLabel(L("File d'attente"))
        queue_title.setStyleSheet("font-size:17px; font-weight:700;")
        header.addWidget(queue_title)
        header.addStretch(1)
        for text, action in ((L("Tout mettre en pause"), "pause_all"), (L("Tout reprendre"), "resume_all"),
                             (L("Effacer les terminés"), "clear_finished")):
            button = QPushButton(text)
            button.clicked.connect(lambda _c=False, a=action: self.engine.job(a))
            header.addWidget(button)
        layout.addLayout(header)
        self.queue = QListWidget()
        self.queue.setSpacing(4)
        self.empty = QLabel(L("Aucun téléchargement pour le moment. Collez un lien ci-dessus."))
        self.empty.setObjectName("subtitle")
        self.empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
        layout.addWidget(self.empty)
        layout.addWidget(self.queue, 1)
        return page

    def _paste(self):
        text = QGuiApplication.clipboard().text().strip()
        if text:
            self.link.setText(text)

    def set_link(self, url):
        self.link.setText(url)

    def analyze(self):
        url = self.link.text().strip()
        if not url:
            return
        self.info.setText(L("Analyse du lien…"))

        def done(result):
            info = result.get("info")
            if not info:
                self.info.setText(result.get("error_message") or result.get("error") or L("Analyse impossible."))
                return
            self.analysis = info
            parts = [info.get("title") or "", info.get("platform_name") or ""]
            if info.get("duration"):
                parts.append(clock(info["duration"]))
            if info.get("entries"):
                parts.append(L("{count} éléments", count=len(info["entries"])))
            self.info.setText("  ·  ".join(p for p in parts if p))
        self.engine.call_async("analyze", done, url=url)

    def start_download(self):
        text = self.link.text().strip()
        if not text:
            return
        media = self.media.currentData()
        quality = self.quality.currentData() if media == "video" else None
        self.engine.download_text(text, media, quality)
        self.link.clear()
        self.info.setText("")
        self.window_.toast(L("Ajouté à la file d'attente."))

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
            item.setSizeHint(row.sizeHint())
            self.queue.insertItem(0, item)
            self.queue.setItemWidget(item, row)
            self.rows[ident] = (item, row)
        for ident in list(self.rows):
            if ident not in seen:
                item, _row = self.rows.pop(ident)
                self.queue.takeItem(self.queue.row(item))
        self.empty.setVisible(not self.rows)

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
