"""Accueil : lien rapide, raccourcis, reprise de lecture, téléchargements en cours et derniers ajouts."""

import datetime

from PySide6.QtCore import QLocale, QSettings, QSize, Qt, QTimer
from PySide6.QtGui import QGuiApplication, QIcon
from PySide6.QtWidgets import (QDialog, QFrame, QGridLayout, QHBoxLayout, QLabel, QLineEdit, QListWidget, QListWidgetItem, QMenu,
                               QProgressBar, QPushButton, QScrollArea, QVBoxLayout, QWidget)

from .. import i18n
from ..i18n import L
from ..season import SeasonBanner, SeasonWishes, Snowfall, current as current_season
from ..util import clock, glyph_icon, is_audio, placeholder, rounded, size

CARD = QSize(232, 131)


class _Row(QWidget):
    """Rangée de vignettes que l'on fait défiler sur le côté."""

    def __init__(self, title, play):
        super().__init__()
        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(8)
        head = QHBoxLayout()
        self.title = QLabel(title)
        self.title.setObjectName("section")
        head.addWidget(self.title)
        head.addStretch(1)
        self.arrows = []
        for glyph, step in (("\uE76B", -1), ("\uE76C", 1)):
            arrow = QPushButton()
            arrow.setIcon(glyph_icon(glyph))
            arrow.setFixedSize(34, 30)
            arrow.setStyleSheet("padding:0;")
            arrow.clicked.connect(lambda _c=False, s=step: self._slide(s))
            head.addWidget(arrow)
            self.arrows.append(arrow)
        layout.addLayout(head)
        self.list = QListWidget()
        self.list.setViewMode(QListWidget.ViewMode.IconMode)
        self.list.setFlow(QListWidget.Flow.LeftToRight)
        self.list.setWrapping(False)
        self.list.setMovement(QListWidget.Movement.Static)
        self.list.setIconSize(CARD)
        self.list.setGridSize(QSize(CARD.width() + 18, CARD.height() + 58))
        self.list.setFixedHeight(CARD.height() + 62)
        self.list.setWordWrap(True)
        self.list.setHorizontalScrollMode(QListWidget.ScrollMode.ScrollPerPixel)
        self.list.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.list.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.list.itemClicked.connect(play)
        # La molette fait défiler la page, pas la rangée.
        self.list.wheelEvent = lambda event: event.ignore()
        layout.addWidget(self.list)
        self.list.horizontalScrollBar().rangeChanged.connect(lambda _a, top: [w.setVisible(top > 0) for w in self.arrows])

    def _slide(self, step):
        bar = self.list.horizontalScrollBar()
        bar.setValue(bar.value() + step * max(CARD.width(), self.list.width() - CARD.width()))

    def fill(self, cards):
        """[(élément, image, texte)]"""
        position = self.list.horizontalScrollBar().value()
        self.list.clear()
        for entry, pixmap, text in cards:
            icon = QIcon(rounded(pixmap, CARD.width(), CARD.height(), 14) if pixmap
                         else placeholder(CARD.width(), CARD.height(), is_audio(entry)))
            item = QListWidgetItem(icon, text)
            item.setTextAlignment(Qt.AlignmentFlag.AlignHCenter | Qt.AlignmentFlag.AlignTop)
            item.setToolTip(entry.get("title") or "")
            item.setData(Qt.ItemDataRole.UserRole, entry)
            self.list.addItem(item)
        self.list.horizontalScrollBar().setValue(position)
        self.setVisible(bool(cards))


class _Active(QFrame):
    """Un téléchargement en cours, avec sa barre."""

    def __init__(self):
        super().__init__()
        self.setObjectName("card")
        layout = QVBoxLayout(self)
        layout.setContentsMargins(16, 10, 16, 12)
        top = QHBoxLayout()
        self.name = QLabel()
        self.name.setTextFormat(Qt.TextFormat.PlainText)
        self.name.setStyleSheet("font-weight:600;")
        self.percent = QLabel()
        top.addWidget(self.name, 1)
        top.addWidget(self.percent)
        self.bar = QProgressBar()
        self.bar.setRange(0, 1000)
        self.bar.setTextVisible(False)
        self.bar.setFixedHeight(6)
        layout.addLayout(top)
        layout.addWidget(self.bar)

    def show_job(self, job):
        fraction = float(job.get("fraction") or 0)
        self.name.setText((job.get("title") or job.get("url") or "")[:110])
        self.percent.setText(f"{int(fraction * 100)} %")
        self.bar.setValue(int(fraction * 1000))


def home_tools(window):
    """{clé : (icône, nom, action)} : tout ce qu'on peut mettre sur l'accueil."""
    def page(name):
        return lambda: window.open_page(name)

    def tool(key):
        return lambda: (window.open_page("tools"), window.tools.choose(key))

    def ideas(**which):
        def run():
            from .discover import IdeasDialog
            IdeasDialog(window, **which).open()
        return run

    def suitcase():
        from ..suitcase import SuitcaseDialog
        SuitcaseDialog(window).exec()

    def checkup():
        from .checkup import CheckupDialog
        CheckupDialog(window).open()

    def receive():
        from .near import NearDialog
        NearDialog(window).open()

    def send():
        from .near import choose
        choose(window)
    return {
        "browser": ("globe", L("Navigateur"), page("browser")), "films": ("\uE8B2", L("Films libres"), page("films")),
        "tools": ("\uE90F", L("Outils"), page("tools")), "devices": ("\uE8EA", L("Mes appareils"), page("devices")),
        "compress": ("\uE7B8", L("Compresser une vidéo"), tool("compress")), "clip": ("\uE8C6", L("Couper un extrait"), tool("clip")),
        "audio": ("\uE8D6", L("Extraire le son"), tool("audio")), "watermark": ("\uE771", L("Retirer un filigrane"), tool("watermark")),
        "burn": ("\uE7F0", L("Incruster les sous-titres"), tool("burn")), "imc": ("\uE77B", L("Calculer mon IMC"), lambda: window.tools.open_body_mass()),
        "send": ("\uE724", L("Envoyer des photos"), send), "receive": ("\uE896", L("Recevoir"), receive),
        "suitcase": ("\uE821", L("Valise de voyage"), suitcase), "ideas": ("\uE82F", L("Idées du moment"), ideas()),
        "tv": ("\uE7F4", L("Ma TV"), ideas(tv=True)), "club": ("\uE7FC", L("Jeux et tops"), ideas(club=True)),
        "space": ("\uE77B", L("Mon espace"), page("space_page")), "planned": ("\uE787", L("Programmé"), page("planned")),
        "checkup": ("\uE95E", L("Bilan de santé"), checkup),
        "library": ("library", L("Bibliothèque"), page("library")), "settings": ("settings", L("Réglages"), page("settings_page")),
    }


def shown_tools(every):
    saved = QSettings().value("home/tools", None)
    if saved is None:
        return ["browser", "films", "tools", "devices"]
    return [key for key in dict.fromkeys(str(saved).split(",")) if key in every]


class ToolsDialog(QDialog):
    """Cocher ce qui est sur l'accueil, glisser pour changer l'ordre."""

    def __init__(self, window):
        super().__init__(window)
        self.setWindowTitle(L("Modifier l'accueil"))
        self.resize(440, 620)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(22, 20, 22, 18)
        layout.setSpacing(12)
        hint = QLabel(L("Cochez ce que vous voulez voir sur l'accueil, et glissez pour changer l'ordre."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        layout.addWidget(hint)
        self.list = QListWidget()
        self.list.setDragDropMode(QListWidget.DragDropMode.InternalMove)
        self.list.setIconSize(QSize(20, 20))
        every = home_tools(window)
        shown = shown_tools(every)
        for key in shown + [k for k in every if k not in shown]:
            item = QListWidgetItem(glyph_icon(every[key][0]), every[key][1])
            item.setData(Qt.ItemDataRole.UserRole, key)
            item.setSizeHint(QSize(0, 42))
            item.setFlags((item.flags() | Qt.ItemFlag.ItemIsUserCheckable) & ~Qt.ItemFlag.ItemIsDropEnabled)
            item.setCheckState(Qt.CheckState.Checked if key in shown else Qt.CheckState.Unchecked)
            self.list.addItem(item)
        layout.addWidget(self.list, 1)
        row = QHBoxLayout()
        row.addStretch(1)
        for text, action, name in ((L("Annuler"), self.reject, ""), (L("Enregistrer"), self.accept, "primary")):
            button = QPushButton(text)
            button.setObjectName(name)
            button.setMinimumHeight(40)
            button.clicked.connect(action)
            row.addWidget(button)
        layout.addLayout(row)

    def chosen(self):
        items = [self.list.item(k) for k in range(self.list.count())]
        return [i.data(Qt.ItemDataRole.UserRole) for i in items if i.checkState() == Qt.CheckState.Checked]


class HomePage(QWidget):
    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.engine = window.engine
        self.setObjectName("page")
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        outer.addWidget(scroll)
        body = QWidget()
        body.setObjectName("page")
        scroll.setWidget(body)
        layout = QVBoxLayout(body)
        layout.setContentsMargins(28, 22, 28, 24)
        layout.setSpacing(20)

        hero = QFrame()
        hero.setObjectName("hero")
        box = QVBoxLayout(hero)
        box.setContentsMargins(26, 24, 26, 24)
        box.setSpacing(6)
        self.date = QLabel("")
        self.date.setObjectName("subtitle")
        top = QHBoxLayout()
        self.hello = QLabel("")
        self.hello.setStyleSheet("font-size:32px; font-weight:800;")
        self.facts = QLabel("")
        self.facts.setObjectName("subtitle")
        top.addWidget(self.hello)
        top.addStretch(1)
        top.addWidget(self.facts, 0, Qt.AlignmentFlag.AlignBottom)
        box.addWidget(self.date)
        box.addLayout(top)
        box.addSpacing(10)
        row = QHBoxLayout()
        row.setSpacing(10)
        self.link = QLineEdit()
        self.link.setPlaceholderText(L("Collez un lien à télécharger"))
        self.link.setClearButtonEnabled(True)
        self.link.returnPressed.connect(self._send)
        paste = QPushButton(L("Coller"))
        paste.setMinimumHeight(46)
        paste.clicked.connect(lambda: self.link.setText(QGuiApplication.clipboard().text().strip()))
        go = QPushButton(L("Télécharger"))
        go.setObjectName("primary")
        go.setMinimumHeight(46)
        go.clicked.connect(self._send)
        row.addWidget(self.link, 1)
        row.addWidget(paste)
        row.addWidget(go)
        box.addLayout(row)
        layout.addWidget(hero)
        self.snowfall = None
        self.season = SeasonBanner(lambda season: SeasonWishes(window.centralWidget(), season))
        layout.addWidget(self.season)

        self.shortcuts = QGridLayout()
        self.shortcuts.setSpacing(12)
        layout.addLayout(self.shortcuts)
        edit = QPushButton(L("Ajouter ou retirer un outil"))
        edit.setIcon(glyph_icon("\uE70F", size=16))
        edit.setFlat(True)
        edit.setCursor(Qt.CursorShape.PointingHandCursor)
        edit.clicked.connect(self.edit_tools)
        layout.addWidget(edit, 0, Qt.AlignmentFlag.AlignHCenter)
        self._tiles()

        self.active_box = QWidget()
        active = QVBoxLayout(self.active_box)
        active.setContentsMargins(0, 0, 0, 0)
        self.active_title = QLabel("")
        self.active_title.setObjectName("section")
        active.addWidget(self.active_title)
        self.active = [_Active() for _ in range(4)]
        for card in self.active:
            active.addWidget(card)
        self.active_box.hide()
        layout.addWidget(self.active_box)

        # « Continuer à regarder » : les vidéos commencées, là où vous vous étiez arrêté.
        self.resume = _Row(L("Continuer à regarder"), self._play)
        layout.addWidget(self.resume)
        self.recent = _Row(L("Ajouts récents"), self._play)
        layout.addWidget(self.recent)
        self.empty = QLabel(L("Votre bibliothèque est vide. Collez un lien ci-dessus, ouvrez le Navigateur ou choisissez un film libre."))
        self.empty.setObjectName("subtitle")
        self.empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.empty.setMinimumHeight(120)
        layout.addWidget(self.empty)
        layout.addStretch(1)

        # Plusieurs vignettes arrivent d'un coup : l'accueil n'est redessiné qu'une fois, et seulement s'il est visible.
        self._later = QTimer(self)
        self._later.setSingleShot(True)
        self._later.setInterval(200)
        self._later.timeout.connect(self._fill)
        self._stale = True
        window.thumbnails.loaded.connect(lambda _u: self.refresh())
        self.engine.library_changed.connect(lambda _l: self.refresh())
        self.engine.jobs_changed.connect(self._jobs)
        self._fill()

    def _tiles(self):
        """Les outils choisis, quatre par ligne. Un clic droit retire une tuile."""
        while self.shortcuts.count():
            self.shortcuts.takeAt(0).widget().deleteLater()
        every = home_tools(self.window_)
        for place, key in enumerate(shown_tools(every)):
            glyph, label, action = every[key]
            tile = QPushButton("  " + label)
            tile.setObjectName("tile")
            tile.setToolTip(label)
            tile.setIcon(glyph_icon(glyph))
            tile.setIconSize(QSize(22, 22))
            tile.setMinimumHeight(58)
            tile.setCursor(Qt.CursorShape.PointingHandCursor)
            tile.clicked.connect(lambda _c=False, run=action: run())
            tile.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
            tile.customContextMenuRequested.connect(lambda at, t=tile, k=key: self._menu(t.mapToGlobal(at), k))
            self.shortcuts.addWidget(tile, place // 4, place % 4)
        for column in range(4):
            self.shortcuts.setColumnStretch(column, 1)

    def _menu(self, where, key):
        menu = QMenu(self)
        remove, edit = menu.addAction(L("Retirer de l'accueil")), menu.addAction(L("Modifier l'accueil"))
        chosen = menu.exec(where)
        if chosen is remove:
            self.keep_tools([k for k in shown_tools(home_tools(self.window_)) if k != key])
        elif chosen is edit:
            self.edit_tools()

    def keep_tools(self, keys):
        QSettings().setValue("home/tools", ",".join(keys))
        self._tiles()

    def edit_tools(self):
        dialog = ToolsDialog(self.window_)
        if dialog.exec():
            self.keep_tools(dialog.chosen())

    def showEvent(self, event):
        super().showEvent(event)
        if self._stale:
            self._later.start()

    def refresh(self):
        self._stale = True
        if self.isVisible():
            self._later.start()

    def _fill(self):
        self._stale = False
        now = datetime.datetime.now()
        self.date.setText(QLocale(i18n.code()).toString(now.date(), "dddd d MMMM").upper())
        season = current_season()
        hello = season.hello if season else L("Bonjour") if 5 <= now.hour < 18 else L("Bonsoir")
        name = str(QSettings().value("profile/name", "") or "").strip()
        self.hello.setText(f"{hello}, {name}" if name else hello)
        self.season.refresh()
        # De la neige (ou des confettis) descend doucement sur l'accueil pendant les fêtes.
        if self.snowfall and (season is None or self.snowfall.season.key != season.key):
            self.snowfall.hide()
            self.snowfall.deleteLater()
            self.snowfall = None
        if season and not self.snowfall:
            self.snowfall = Snowfall(self, season)
            self.snowfall.show()
            self.snowfall.raise_()
        entries = [e for e in (self.engine.library or {}).get("entries") or [] if e.get("exists")]
        sounds = sum(1 for e in entries if is_audio(e))
        total = sum(float(e.get("filesize") or 0) for e in entries)
        self.facts.setText("   ·   ".join((f'{L("Vidéos")} : {len(entries) - sounds}', f'{L("Sons")} : {sounds}',
                                           size(total))) if entries else "")
        settings, thumbnails = QSettings(), self.window_.thumbnails
        started = []
        for entry in entries:
            if len(started) == 20:
                break
            position = 0 if is_audio(entry) else int(settings.value("pos/" + (entry.get("filepath") or ""), 0) or 0)
            if position > 0:
                started.append((entry, thumbnails.for_entry(entry),
                                (entry.get("title") or "")[:34] + "\n" + L("Reprendre à {time}", time=clock(position / 1000))))
        self.resume.fill(started)
        self.recent.fill([(e, thumbnails.for_entry(e), (e.get("title") or "")[:34] + "\n" + (clock(e["duration"]) if e.get("duration") else ""))
                          for e in entries[:24]])
        self.empty.setVisible(not entries)

    def _jobs(self, jobs):
        active = [j for j in jobs if j.get("active")]
        if not active and self.active_box.isHidden():
            return
        self.active_box.setVisible(bool(active))
        self.active_title.setText(L("En cours ({count})", count=len(active)))
        for card, job in zip(self.active, active + [None] * len(self.active)):
            card.setVisible(job is not None)
            if job:
                card.show_job(job)

    def _send(self):
        text = self.link.text().strip()
        if text:
            self.window_.open_download(text, start=True)
            self.link.clear()

    def _play(self, item):
        entry = item.data(Qt.ItemDataRole.UserRole)
        if entry:
            self.window_.play_path(entry.get("filepath"))
