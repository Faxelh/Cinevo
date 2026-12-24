"""Films libres : les films du domaine public des collections d'Internet Archive (classiques du cinéma,
dessins animés, séries anciennes), à regarder tout de suite ou à télécharger, sans compte."""

import html
import json
import os
import re
from urllib.parse import quote, urlencode

from PySide6.QtCore import QSize, Qt, QTimer, QUrl
from PySide6.QtGui import QIcon
from PySide6.QtNetwork import QNetworkAccessManager, QNetworkReply, QNetworkRequest
from PySide6.QtWidgets import (QFrame, QHBoxLayout, QLabel, QLineEdit, QListWidget, QListWidgetItem, QPushButton,
                               QScrollArea, QStackedWidget, QVBoxLayout, QWidget)

from ..i18n import L
from ..sites import open_outside
from ..util import FlowLayout, clock, placeholder, rounded, size

SEARCH = "https://archive.org/advancedsearch.php?"
PER_PAGE = 48
CARD = (208, 156)
# Titres pour adultes mal rangés dans les collections générales.
UNWANTED = re.compile(r"\b(sex|sexy|nude|nudes|nudist\w*|naked|[eé]roti\w*|porn\w*|xxx|strip[- ]?teas\w*|stripper\w*|burlesque|libertin\w*|"
                      r"pervers\w*|molest\w*)\b|dr\.?sex|nudist", re.I)
# Les collections contiennent aussi des films récents encore protégés, déposés par des particuliers. On ne garde que
# ce qui est libre : sorti avant 1931, ou d'avant 1964 et signalé comme appartenant au domaine public.
FREE = "(year:[1880 TO 1930] OR (year:[1931 TO 1963] AND licenseurl:*publicdomain*))"


def genres():
    return [("feature_films", L("Tous les films")), ("Comedy_Films", L("Comédie")), ("SciFi_Horror", L("Science-fiction et horreur")),
            ("Film_Noir", L("Film noir")), ("silent_films", L("Cinéma muet")), ("animationandcartoons", L("Dessins animés")),
            ("classic_tv", L("Séries anciennes"))]


def one(value):
    """L'API donne parfois une liste à la place d'un texte."""
    if isinstance(value, list):
        value = value[0] if value else ""
    return str(value or "").strip()


def search_url(collection, text="", french=False, page=1):
    query = f"collection:{collection} AND mediatype:movies AND {FREE}"
    words = re.sub(r'[^\w\s\'-]', " ", text).strip()
    if words:
        query += " AND " + " AND ".join(f'(title:"{w}" OR subject:"{w}" OR creator:"{w}")' for w in words.split()[:6])
    if french:
        query += " AND (language:french OR language:fre OR language:fr)"
    fields = [("fl[]", f) for f in ("identifier", "title", "year", "runtime")]
    return SEARCH + urlencode([("q", query), *fields, ("sort[]", "downloads desc"), ("rows", PER_PAGE),
                               ("page", page), ("output", "json")])


def parse_results(data):
    """[(numéro, titre, année)] et le nombre total."""
    response = data.get("response") or {}
    films = []
    for doc in response.get("docs") or []:
        ident = one(doc.get("identifier"))
        title = one(doc.get("title")) or ident.replace("_", " ").replace("-", " ")
        if ident and not UNWANTED.search(f"{ident.replace('_', ' ')} {title}"):
            films.append((ident, title, one(doc.get("year"))[:4]))
    return films, int(response.get("numFound") or 0)


def seconds(value):
    """« 5400.2 », « 1:30:00 » ou « 90:00 » en secondes."""
    text = one(value)
    try:
        parts = [float(p) for p in text.split(":")]
    except ValueError:
        return 0
    total = 0
    for part in parts:
        total = total * 60 + part
    return int(total)


def parse_videos(ident, data):
    """Les vidéos d'une fiche (la meilleure version MP4 de chacune) : [{title, url, size, height, duration}]."""
    best = {}
    for item in data.get("files") or []:
        name = one(item.get("name"))
        stem, ext = os.path.splitext(name)
        if ext.lower() not in (".mp4", ".m4v") or UNWANTED.search(name.replace("_", " ")):
            continue
        key = re.sub(r"(_512kb|_edit|\.ia|_hd|_ipod)$", "", stem, flags=re.I)
        try:
            weight = int(one(item.get("size")) or 0)
        except ValueError:
            weight = 0
        height = int(one(item.get("height"))) if one(item.get("height")).isdigit() else 0
        video = {"title": os.path.basename(key).replace("_", " "), "url": f"https://archive.org/download/{quote(ident)}/{quote(name)}",
                 "size": weight, "height": height, "duration": seconds(item.get("length"))}
        if key not in best or (height, weight) > (best[key]["height"], best[key]["size"]):
            best[key] = video
    return [best[key] for key in sorted(best, key=str.lower)]


def plain(text):
    """Description sans HTML."""
    if isinstance(text, list):
        text = "\n".join(str(t) for t in text)
    text = re.sub(r"(?i)<br\s*/?>|</p>|</div>", "\n", text or "")
    text = html.unescape(re.sub(r"<[^>]+>", "", text))
    return re.sub(r"\n\s*\n+", "\n\n", text).strip()[:1800]


class FilmsPage(QWidget):
    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.setObjectName("page")
        self.network = QNetworkAccessManager(self)
        self.collection = "feature_films"
        self.french = False
        self.page, self.total, self.busy, self.request = 0, 0, False, 0
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        self.stack = QStackedWidget()
        outer.addWidget(self.stack)
        self.stack.addWidget(self._catalogue())
        self.detail = _Detail(self)
        self.stack.addWidget(self.detail)
        window.thumbnails.loaded.connect(self._poster)

    def _catalogue(self):
        page = QWidget()
        layout = QVBoxLayout(page)
        layout.setContentsMargins(28, 22, 28, 10)
        layout.setSpacing(12)
        title = QLabel(L("Films libres"))
        title.setObjectName("title")
        layout.addWidget(title)
        hero = QFrame()
        hero.setObjectName("hero")
        box = QVBoxLayout(hero)
        box.setContentsMargins(20, 16, 20, 16)
        box.setSpacing(12)
        hint = QLabel(L("Classiques, dessins animés et séries d'avant 1964 signalés comme libres de droits (domaine public, États-Unis) "
                        "sur Internet Archive. Sans compte : regardez tout de suite, ou téléchargez."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        box.addWidget(hint)
        row = QHBoxLayout()
        self.search = QLineEdit()
        self.search.setPlaceholderText(L("Rechercher un film, un acteur, un thème"))
        self.search.setClearButtonEnabled(True)
        self.search.returnPressed.connect(self.reload)
        go = QPushButton(L("Rechercher"))
        go.setObjectName("primary")
        go.setMinimumHeight(44)
        go.clicked.connect(self.reload)
        row.addWidget(self.search, 1)
        row.addWidget(go)
        box.addLayout(row)
        chips = QWidget()
        flow = FlowLayout(chips, 8)
        self.chips = {}
        for key, label in genres():
            chip = QPushButton(label)
            chip.setObjectName("chip")
            chip.setCheckable(True)
            chip.setChecked(key == self.collection)
            chip.clicked.connect(lambda _c=False, k=key: self._choose(k))
            flow.addWidget(chip)
            self.chips[key] = chip
        self.french_chip = QPushButton(L("En français"))
        self.french_chip.setObjectName("chip")
        self.french_chip.setCheckable(True)
        self.french_chip.clicked.connect(self._toggle_french)
        flow.addWidget(self.french_chip)
        box.addWidget(chips)
        layout.addWidget(hero)
        self.status = QLabel("")
        self.status.setObjectName("subtitle")
        layout.addWidget(self.status)
        self.grid = QListWidget()
        self.grid.setViewMode(QListWidget.ViewMode.IconMode)
        self.grid.setResizeMode(QListWidget.ResizeMode.Adjust)
        self.grid.setMovement(QListWidget.Movement.Static)
        self.grid.setUniformItemSizes(True)
        self.grid.setIconSize(QSize(*CARD))
        self.grid.setGridSize(QSize(CARD[0] + 22, CARD[1] + 62))
        self.grid.setWordWrap(True)
        self.grid.setVerticalScrollMode(QListWidget.ScrollMode.ScrollPerPixel)
        self.grid.verticalScrollBar().setSingleStep(28)
        self.grid.itemClicked.connect(lambda item: self.open_film(item.data(Qt.ItemDataRole.UserRole)))
        self.grid.verticalScrollBar().valueChanged.connect(self._scrolled)
        layout.addWidget(self.grid, 1)
        return page

    # -- liste ------------------------------------------------------------

    def showEvent(self, event):
        super().showEvent(event)
        if not self.page and not self.busy:
            self.reload()       # la première fois seulement, quand on ouvre la page

    def _choose(self, key):
        self.collection = key
        for name, chip in self.chips.items():
            chip.setChecked(name == key)
        self.reload()

    def _toggle_french(self):
        self.french = self.french_chip.isChecked()
        self.reload()

    def reload(self):
        self.grid.clear()
        self.items = {}
        self.page, self.total, self.busy = 0, 0, False
        self.request += 1
        self._more()

    def _scrolled(self, value):
        bar = self.grid.verticalScrollBar()
        if value > bar.maximum() - 500 and self.page * PER_PAGE < self.total:
            self._more()

    def fetch(self, url, callback):
        request = QNetworkRequest(QUrl(url))
        request.setTransferTimeout(20_000)
        request.setRawHeader(b"User-Agent", b"Cinevo")
        reply = self.network.get(request)

        def done():
            data = None
            if reply.error() == QNetworkReply.NetworkError.NoError:
                try:
                    data = json.loads(bytes(reply.readAll()).decode("utf-8", "replace"))
                except ValueError:
                    data = None
            reply.deleteLater()
            callback(data if isinstance(data, dict) else None)
        reply.finished.connect(done)

    def _more(self):
        if self.busy:
            return
        self.busy = True
        request = self.request
        self.status.setText(L("Recherche…"))

        def done(data):
            if request != self.request:
                return          # une autre recherche est partie entre-temps
            self.busy = False
            if data is None:
                self.status.setText(L("Internet Archive ne répond pas pour le moment. Vérifiez la connexion et réessayez."))
                return
            films, self.total = parse_results(data)
            self.page += 1
            for film in films:
                self._add(film)
            self.status.setText(L("{count} titres", count=f"{self.total:,}".replace(",", " ")) if self.total else L("Aucun résultat"))
        self.fetch(search_url(self.collection, self.search.text(), self.french, self.page + 1), done)

    def _add(self, film):
        ident, title, year = film
        if ident in self.items:
            return
        item = QListWidgetItem(self._icon(ident), title[:60] + (f"\n{year}" if year else ""))
        item.setTextAlignment(Qt.AlignmentFlag.AlignHCenter | Qt.AlignmentFlag.AlignTop)
        item.setData(Qt.ItemDataRole.UserRole, film)
        item.setToolTip(title)
        self.items[ident] = item
        self.grid.addItem(item)

    @staticmethod
    def image(ident):
        return f"https://archive.org/services/img/{quote(ident)}"

    def _icon(self, ident):
        pixmap = self.window_.thumbnails.get(self.image(ident))
        return QIcon(rounded(pixmap, *CARD, 12) if pixmap else placeholder(*CARD))

    def _poster(self, url):
        if not url.startswith("https://archive.org/services/img/"):
            return
        for ident, item in getattr(self, "items", {}).items():
            if self.image(ident) == url:
                item.setIcon(self._icon(ident))
                break
        # Les affiches se chargent par petits groupes : on demande les suivantes.
        QTimer.singleShot(0, self._ask_posters)

    def _ask_posters(self):
        thumbnails = self.window_.thumbnails
        for ident in list(getattr(self, "items", {})):
            if len(thumbnails.pending) >= 24:
                break
            if self.image(ident) not in thumbnails.memory:
                thumbnails.get(self.image(ident))

    # -- fiche ------------------------------------------------------------

    def open_film(self, film):
        self.detail.show_film(film)
        self.stack.setCurrentWidget(self.detail)

    def back(self):
        self.stack.setCurrentIndex(0)


class _Detail(QScrollArea):
    """Fiche d'un film : image, histoire, et la ou les vidéos à regarder ou télécharger."""

    def __init__(self, films):
        super().__init__()
        self.films = films
        self.film = None
        self.videos = []
        self.setWidgetResizable(True)
        self.setFrameShape(QFrame.Shape.NoFrame)
        self.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        body = QWidget()
        body.setObjectName("page")
        self.setWidget(body)
        layout = QVBoxLayout(body)
        layout.setContentsMargins(28, 22, 28, 24)
        layout.setSpacing(16)
        back = QPushButton(L("‹ Tous les films"))
        back.clicked.connect(films.back)
        layout.addWidget(back, 0, Qt.AlignmentFlag.AlignLeft)
        hero = QFrame()
        hero.setObjectName("hero")
        row = QHBoxLayout(hero)
        row.setContentsMargins(24, 24, 24, 24)
        row.setSpacing(26)
        self.poster = QLabel()
        self.poster.setFixedSize(320, 240)
        row.addWidget(self.poster, 0, Qt.AlignmentFlag.AlignTop)
        side = QVBoxLayout()
        side.setSpacing(10)
        self.title = QLabel()
        self.title.setTextFormat(Qt.TextFormat.PlainText)
        self.title.setWordWrap(True)
        self.title.setStyleSheet("font-size:26px; font-weight:800;")
        self.facts = QLabel()
        self.facts.setObjectName("subtitle")
        self.facts.setTextFormat(Qt.TextFormat.PlainText)
        button_row = QWidget()
        buttons = FlowLayout(button_row, 8)
        self.watch = QPushButton("▶   " + L("Regarder"))
        self.watch.setObjectName("primary")
        self.watch.setMinimumHeight(46)
        self.watch.clicked.connect(lambda: self._watch(0))
        self.save = QPushButton(L("Télécharger"))
        self.save.setMinimumHeight(46)
        self.save.clicked.connect(lambda: self._save(0))
        page = QPushButton(L("Voir la page d'origine"))
        page.setMinimumHeight(46)
        page.clicked.connect(lambda: open_outside(f"https://archive.org/details/{quote(self.film[0])}"))
        for button in (self.watch, self.save, page):
            buttons.addWidget(button)
        self.story = QLabel()
        self.story.setTextFormat(Qt.TextFormat.PlainText)
        self.story.setWordWrap(True)
        side.addWidget(self.title)
        side.addWidget(self.facts)
        side.addWidget(button_row)
        side.addWidget(self.story)
        side.addStretch(1)
        row.addLayout(side, 1)
        layout.addWidget(hero)
        self.list_title = QLabel(L("Toutes les vidéos"))
        self.list_title.setObjectName("section")
        layout.addWidget(self.list_title)
        self.list = QVBoxLayout()
        self.list.setSpacing(8)
        layout.addLayout(self.list)
        layout.addStretch(1)
        films.window_.thumbnails.loaded.connect(self._poster)

    def show_film(self, film):
        self.film, self.videos = film, []
        ident, title, year = film
        self.title.setText(title)
        self.facts.setText(year)
        self.story.setText(L("Chargement…"))
        self.watch.setEnabled(False)
        self.save.setEnabled(False)
        self._fill_list()
        self._poster(self.films.image(ident))
        self.verticalScrollBar().setValue(0)

        def done(data):
            if self.film is not film:
                return
            if not data:
                self.story.setText(L("Internet Archive ne répond pas pour le moment. Vérifiez la connexion et réessayez."))
                return
            meta = data.get("metadata") or {}
            self.videos = parse_videos(ident, data)
            self.story.setText(plain(meta.get("description")))
            first = self.videos[0] if len(self.videos) == 1 else {}
            facts = [one(meta.get("year"))[:4] or year, one(meta.get("creator"))[:80],
                     clock(first["duration"]) if first.get("duration") else "",
                     f"{first['height']}p" if first.get("height") else "", size(first["size"]) if first.get("size") else "",
                     L("{count} vidéos", count=len(self.videos)) if len(self.videos) > 1 else ""]
            self.facts.setText("  ·  ".join(f for f in facts if f))
            if not self.videos:
                self.facts.setText(L("Aucune vidéo lisible ici : voyez la page d'origine."))
            self.watch.setEnabled(bool(self.videos))
            self.save.setEnabled(bool(self.videos))
            self._fill_list()
        self.films.fetch(f"https://archive.org/metadata/{quote(ident)}", done)

    def _poster(self, url):
        if self.film and url == self.films.image(self.film[0]):
            pixmap = self.films.window_.thumbnails.get(url)
            self.poster.setPixmap(rounded(pixmap, 320, 240, 16) if pixmap else placeholder(320, 240))

    def _fill_list(self):
        while self.list.count():
            self.list.takeAt(0).widget().deleteLater()
        several = len(self.videos) > 1
        self.list_title.setVisible(several)
        self.save.setVisible(not several)
        for index, video in enumerate(self.videos[:200] if several else []):
            card = QFrame()
            card.setObjectName("card")
            row = QHBoxLayout(card)
            row.setContentsMargins(16, 10, 12, 10)
            name = QLabel(video["title"])
            name.setTextFormat(Qt.TextFormat.PlainText)
            name.setWordWrap(True)
            info = QLabel("  ·  ".join(p for p in (clock(video["duration"]) if video["duration"] else "",
                                                   size(video["size"]) if video["size"] else "") if p))
            info.setObjectName("subtitle")
            play = QPushButton("▶")
            play.setToolTip(L("Regarder"))
            play.clicked.connect(lambda _c=False, i=index: self._watch(i))
            save = QPushButton(L("Télécharger"))
            save.clicked.connect(lambda _c=False, i=index: self._save(i))
            row.addWidget(name, 1)
            for widget in (info, play, save):
                row.addWidget(widget)
            self.list.addWidget(card)

    def _name(self, video):
        return self.film[1] if len(self.videos) == 1 else f"{self.film[1]} - {video['title']}"

    def _watch(self, index):
        self.films.window_.play_stream([(v["url"], self._name(v)) for v in self.videos], index)

    def _save(self, index):
        video = self.videos[index]
        self.films.window_.engine.download(video["url"], "video", "Meilleure", title=self._name(video))
        self.films.window_.toast(L("Ajouté à la file d'attente."))
