"""Navigateur intégré (Chromium) : sites favoris, téléchargement de la vidéo affichée, connexions
gardées (et partagées avec le moteur pour les vidéos réservées aux comptes connectés), et bouton
magique des reels (suivant / précédent / enchaînement automatique) sur Facebook, Instagram et
YouTube Shorts."""

import datetime
import json
import os
import re
import shutil
import time

from PySide6.QtCore import QSettings, QSize, Qt, QTimer, QUrl, Signal
from PySide6.QtGui import QColor, QIcon, QKeySequence, QShortcut
from PySide6.QtWebEngineCore import QWebEnginePage, QWebEngineProfile, QWebEngineSettings
from PySide6.QtWebEngineWidgets import QWebEngineView
from PySide6.QtWidgets import (QFrame, QGridLayout, QHBoxLayout, QLabel, QLineEdit, QMenu, QProgressBar,
                               QPushButton, QScrollArea, QSizePolicy, QStackedWidget, QTabBar, QToolButton, QVBoxLayout, QWidget)

from .. import edge, i18n, theme
from ..i18n import L
from ..sites import SERVICES, SITES, badge, is_watch_page, open_outside, service_for
from ..util import glyph_icon, icon_button

DARK = "#2B2E37"        # boutons posés sur la page : opaques, pour ne pas la recomposer à chaque image

# Adresse du reel / de la vidéo visible plutôt que celle du fil (la même idée que sur iPhone).
# Si l'adresse désigne déjà une vidéo précise, c'est elle : un lien voisin serait une autre vidéo.
PROBE = """(function(){try{if(/[/](reel|reels|shorts|videos?|status|p)[/][^/?#]*[0-9A-Za-z_-]{5,}|[/]watch[/]?[?].*v=/.test(
location.pathname+location.search))return location.href;var vs=[].slice.call(document.querySelectorAll('video'));var best=null,score=0;
vs.forEach(function(v){var r=v.getBoundingClientRect(),w=Math.max(0,Math.min(r.right,innerWidth)-Math.max(r.left,0)),
h=Math.max(0,Math.min(r.bottom,innerHeight)-Math.max(r.top,0)),s=w*h+(!v.paused?1e8:0);if(w*h>0&&s>score){score=s;best=v;}});
if(best){var n=best;for(var i=0;i<8&&n;i++,n=n.parentElement){if(n.querySelectorAll('video').length>1)break;var a=n.querySelector&&n.querySelector(
'a[href*="/reel/"],a[href*="/reels/"],a[href*="/videos/"],a[href*="/status/"],a[href*="/video/"],a[href*="/p/"]');
if(a)return a.href;}}return location.href;}catch(e){return location.href;}})()"""


# Sites dont les connexions peuvent servir aux téléchargements (comptes connectés).
ACCOUNTS = [("YouTube", ("youtube.com", "google.com"), ("SAPISID", "__Secure-3PSID", "LOGIN_INFO")),
            ("Facebook", ("facebook.com",), ("c_user",)),
            ("Instagram", ("instagram.com",), ("sessionid",)),
            ("TikTok", ("tiktok.com",), ("sessionid", "sid_tt")),
            ("X", ("x.com", "twitter.com"), ("auth_token",)),
            ("Threads", ("threads.net", "threads.com"), ("sessionid",)),
            ("Snapchat", ("snapchat.com",), ("sc-a-nonce", "__Host-sc-a-session")),
            ("Pinterest", ("pinterest.com", "pinterest.fr"), ("_pinterest_sess",)),
            ("Vimeo", ("vimeo.com",), ("vimeo",)),
            ("Dailymotion", ("dailymotion.com",), ("access_token", "dmaid"))]
MEDIA_DOMAINS = tuple(d for _name, domains, _keys in ACCOUNTS for d in domains) + (
    "youtu.be", "fb.watch", "googlevideo.com", "twitch.tv", "reddit.com", "bilibili.com", "rumble.com",
    "kwai.com", "likee.video", "soundcloud.com")


def media_domain(domain):
    domain = domain.lstrip(".").lower()
    return any(domain == d or domain.endswith("." + d) for d in MEDIA_DOMAINS)


def _reel_script():
    path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "reel.js")
    try:
        with open(path, encoding="utf-8") as handle:
            return handle.read()
    except OSError:
        return ""


# Couleur de fond de la page (vide si elle n'en a pas : c'est alors du blanc).
BACKGROUND = """(function(){try{var e=[document.body,document.documentElement];for(var i=0;i<2;i++){if(!e[i])continue;
var c=getComputedStyle(e[i]).backgroundColor;if(c&&c!=='transparent'&&!/, 0[)]$/.test(c))return c;}return '';}catch(x){return '';}})()"""


class _Page(QWebEnginePage):
    """Page d'un onglet. Les liens « nouvel onglet » (connexion, liens de YouTube…) ouvrent un vrai onglet."""

    def __init__(self, browser, parent):
        super().__init__(browser.profile, parent)
        self.browser = browser

    def createWindow(self, kind):
        background = kind == QWebEnginePage.WebWindowType.WebBrowserBackgroundTab
        return self.browser.new_tab(activate=not background, start=False).view.page()


class _TabBar(QTabBar):
    """Barre d'onglets : clic du milieu pour fermer, croix discrète à droite de chaque onglet."""
    closing = Signal(int)

    def add(self, title):
        index = self.addTab(title)
        cross = icon_button("close", L("Fermer l'onglet"), 10)
        cross.setObjectName("tabClose")
        cross.setFixedSize(20, 20)
        cross.setFocusPolicy(Qt.FocusPolicy.NoFocus)
        cross.clicked.connect(lambda: self.closing.emit(self._index_of(cross)))
        self.setTabButton(index, QTabBar.ButtonPosition.RightSide, cross)
        return index

    def _index_of(self, cross):
        return next((i for i in range(self.count()) if self.tabButton(i, QTabBar.ButtonPosition.RightSide) is cross), -1)

    def mouseReleaseEvent(self, event):
        if event.button() == Qt.MouseButton.MiddleButton:
            self.closing.emit(self.tabAt(event.position().toPoint()))
            return
        super().mouseReleaseEvent(event)


class _Tab:
    """Un onglet : sa page, l'adresse à charger quand on l'ouvrira, et la couleur de fond connue."""

    def __init__(self, view, pending=None, title=""):
        self.view = view
        self.pending = pending
        self.title = title
        self.blank = True
        self.crashes = []
        self.probed = 0
        self.color = None
        self.edge = False        # abonnement affiché par Edge


class _History:
    """Pages visitées, gardées dans un petit fichier sur l'ordinateur."""
    MOST = 100

    def __init__(self, folder):
        self.path = os.path.join(folder, "navigateur-historique.json")
        try:
            with open(self.path, encoding="utf-8") as handle:
                self.items = [i for i in json.load(handle) if isinstance(i, dict) and i.get("url")]
        except (OSError, ValueError, TypeError):
            self.items = []

    def add(self, url, title):
        known = next((i for i in self.items[:1] if i["url"] == url), None)
        if known and known.get("title") == title:
            return
        self.items = ([{"url": url, "title": title or url, "date": time.time()}] + [i for i in self.items if i["url"] != url])[:self.MOST]
        self._save()

    def clear(self):
        self.items = []
        self._save()

    def _save(self):
        try:
            os.makedirs(os.path.dirname(self.path), exist_ok=True)
            with open(self.path + ".tmp", "w", encoding="utf-8") as handle:
                json.dump(self.items, handle, ensure_ascii=False)
            os.replace(self.path + ".tmp", self.path)
        except OSError:
            pass


class _StartPage(QScrollArea):
    """Page de départ d'un onglet : recherche, services choisis, sites et historique."""

    def __init__(self, browser):
        super().__init__()
        self.browser = browser
        self.setWidgetResizable(True)
        self.setFrameShape(QFrame.Shape.NoFrame)
        body = QWidget()
        body.setObjectName("page")
        self.setWidget(body)
        outer = QHBoxLayout(body)
        outer.addStretch(1)
        column = QWidget()
        column.setMaximumWidth(1180)
        column.setMinimumWidth(620)
        outer.addWidget(column, 14)
        outer.addStretch(1)
        layout = QVBoxLayout(column)
        layout.setContentsMargins(10, 30, 10, 30)
        layout.setSpacing(14)
        hero = QFrame()
        hero.setObjectName("hero")
        box = QVBoxLayout(hero)
        box.setContentsMargins(24, 22, 24, 22)
        box.setSpacing(14)
        title = QLabel(L("Que voulez-vous regarder ?"))
        title.setStyleSheet("font-size:28px; font-weight:800;")
        box.addWidget(title)
        row = QHBoxLayout()
        self.search = QLineEdit()
        self.search.setPlaceholderText(L("Collez un lien, le nom d'un site ou une recherche"))
        self.search.returnPressed.connect(lambda: browser.go(self.search.text()))
        go = QPushButton(L("Rechercher"))
        go.setObjectName("primary")
        go.setMinimumHeight(46)
        go.clicked.connect(lambda: browser.go(self.search.text()))
        row.addWidget(self.search, 1)
        row.addWidget(go)
        box.addLayout(row)
        layout.addWidget(hero)

        head = QHBoxLayout()
        head.addWidget(self._section(L("Mes services")))
        head.addStretch(1)
        choose = QPushButton(L("Choisir mes services"))
        self.menu = QMenu(choose)
        chosen = self._chosen()
        for name, _url, color, _domains in SERVICES:
            action = self.menu.addAction(badge(name, color), name)
            action.setCheckable(True)
            action.setChecked(name in chosen)
            action.toggled.connect(self._services_changed)
        choose.clicked.connect(lambda: self.menu.exec(choose.mapToGlobal(choose.rect().bottomLeft())))
        head.addWidget(choose)
        layout.addSpacing(6)
        layout.addLayout(head)
        self.hint = QLabel(L("Connectez-vous et regardez ici, dans Cinevo : votre connexion est gardée. Leurs vidéos sont verrouillées, "
                             "elles se regardent mais ne se téléchargent pas.") if edge.available() else
                           L("Connectez-vous et parcourez leur catalogue ici : Cinevo garde votre connexion. Leurs vidéos sont verrouillées : "
                             "la lecture s'ouvre dans le navigateur de votre ordinateur."))
        self.hint.setObjectName("subtitle")
        self.hint.setWordWrap(True)
        layout.addWidget(self.hint)
        self.services = QVBoxLayout()
        layout.addLayout(self.services)
        layout.addSpacing(6)
        layout.addWidget(self._section(L("Sites de vidéos")))
        layout.addWidget(self._tiles([(n, c, (lambda u=u: browser.load(u))) for n, u, c in SITES]))
        layout.addSpacing(6)
        self.past = QWidget()
        self.past_layout = QVBoxLayout(self.past)
        self.past_layout.setContentsMargins(0, 0, 0, 0)
        layout.addWidget(self.past)
        layout.addStretch(1)
        self._fill_services()

    @staticmethod
    def _chosen():
        saved = QSettings().value("services", None)
        if saved is None:
            return [s[0] for s in SERVICES[:6]]
        return [saved] if isinstance(saved, str) else list(saved)

    def _services_changed(self, _on):
        QSettings().setValue("services", [a.text() for a in self.menu.actions() if a.isChecked()])
        self._fill_services()

    @staticmethod
    def _empty(layout):
        while layout.count():
            widget = layout.takeAt(0).widget()
            if widget:
                widget.hide()
                widget.deleteLater()

    def _fill_services(self):
        self._empty(self.services)
        chosen = self._chosen()
        self.services.addWidget(self._tiles([(s[0], s[2], (lambda u=s[1]: self.browser.load(u))) for s in SERVICES if s[0] in chosen]))

    def showEvent(self, event):
        super().showEvent(event)
        self.fill_history()

    def fill_history(self):
        self._empty(self.past_layout)
        items = self.browser.history.items[:8]
        if not items:
            return
        head = QWidget()
        row = QHBoxLayout(head)
        row.setContentsMargins(0, 0, 0, 0)
        row.addWidget(self._section(L("Historique")))
        row.addStretch(1)
        clear = QPushButton(L("Supprimer l'historique"))
        clear.clicked.connect(lambda: [self.browser.history.clear(), self.fill_history()])
        row.addWidget(clear)
        self.past_layout.addWidget(head)
        for item in items:
            host = QUrl(item["url"]).host()
            known = next(((n, c) for n, u, c in SITES if QUrl(u).host().split(".")[-2:] == host.split(".")[-2:]), None) \
                or next(((s[0], s[2]) for s in SERVICES if service_for(item["url"]) is s), (host.removeprefix("www.")[:1].upper() or "?", "#64748B"))
            when = datetime.datetime.fromtimestamp(item.get("date") or 0).strftime("%d/%m · %H:%M")
            line = QPushButton("  " + self.fontMetrics().elidedText(str(item["title"]), Qt.TextElideMode.ElideRight, 620).replace("&", "&&") + f"   ·   {host}   ·   {when}")
            line.setIcon(badge(*known, 48))
            line.setIconSize(QSize(26, 26))
            line.setToolTip(item["url"])
            line.setCursor(Qt.CursorShape.PointingHandCursor)
            line.setStyleSheet("text-align:left; padding:10px 14px;")
            line.clicked.connect(lambda _c=False, u=item["url"]: self.browser.load(u))
            self.past_layout.addWidget(line)

    @staticmethod
    def _section(text):
        label = QLabel(text)
        label.setObjectName("section")
        return label

    @staticmethod
    def _tiles(items):
        """Grandes tuiles : pastille au-dessus, nom en dessous."""
        box = QWidget()
        grid = QGridLayout(box)
        grid.setContentsMargins(0, 0, 0, 0)
        grid.setSpacing(12)
        for index, (name, color, action) in enumerate(items):
            tile = QToolButton()
            tile.setText(name)
            tile.setToolButtonStyle(Qt.ToolButtonStyle.ToolButtonTextUnderIcon)
            tile.setObjectName("siteTile")
            tile.setIcon(badge(name, color, 96))
            tile.setIconSize(QSize(46, 46))
            tile.setFixedHeight(104)
            tile.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
            tile.setCursor(Qt.CursorShape.PointingHandCursor)
            tile.clicked.connect(lambda _c=False, a=action: a())
            grid.addWidget(tile, index // 6, index % 6)
        for column in range(6):
            grid.setColumnStretch(column, 1)
        lines = (len(items) + 5) // 6
        box.setFixedHeight(max(0, lines * 116 - 12))
        return box


class BrowserPage(QWidget):
    FREEZE_AFTER = 5 * 60        # secondes : un onglet caché et muet s'endort (moins de mémoire et de chauffe)

    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.setObjectName("page")
        self.reel_js = _reel_script()
        self.reel_auto = QSettings().value("reelAuto", False, type=bool)
        self.reel_ads = QSettings().value("reelSkipAds", False, type=bool)
        from ..engine import data_dir
        self.profile = QWebEngineProfile("Cinevo", self)
        self.profile.setPersistentStoragePath(os.path.join(data_dir(), "navigateur"))
        self.profile.setCachePath(os.path.join(data_dir(), "navigateur-cache"))
        self.profile.setPersistentCookiesPolicy(QWebEngineProfile.PersistentCookiesPolicy.ForcePersistentCookies)
        self.history = _History(data_dir())
        self.edge_folder = os.path.join(data_dir(), "navigateur-services")
        self.cookies = {}
        store = self.profile.cookieStore()
        store.cookieAdded.connect(self._cookie_added)
        store.cookieRemoved.connect(self._cookie_removed)
        store.loadAllCookies()

        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)

        # Onglets
        strip = QWidget()
        strip.setObjectName("tabStrip")
        strip_layout = QHBoxLayout(strip)
        strip_layout.setContentsMargins(10, 8, 10, 0)
        strip_layout.setSpacing(4)
        self.bar = _TabBar()
        self.bar.setObjectName("browserTabs")
        self.bar.setMovable(True)
        self.bar.setExpanding(False)
        self.bar.setDrawBase(False)
        self.bar.setElideMode(Qt.TextElideMode.ElideRight)
        self.bar.setUsesScrollButtons(True)
        self.bar.setIconSize(QSize(16, 16))
        self.bar.currentChanged.connect(self._tab_changed)
        self.bar.closing.connect(self.close_tab)
        self.bar.tabMoved.connect(lambda a, b: self.tabs.insert(b, self.tabs.pop(a)))
        plus = icon_button("add", L("Nouvel onglet"), 14)
        plus.clicked.connect(lambda: self.new_tab())
        strip_layout.addWidget(self.bar, 0)
        strip_layout.addWidget(plus)
        strip_layout.addStretch(1)
        layout.addWidget(strip)

        bar = QWidget()
        bar.setObjectName("browserBar")
        bar_layout = QHBoxLayout(bar)
        bar_layout.setContentsMargins(10, 8, 10, 8)
        self.back_button = icon_button("back", L("Précédent"))
        self.forward_button = icon_button("forward", L("Suivant"))
        self.reload_button = icon_button("refresh", L("Recharger"))
        home = icon_button("home", L("Accueil du navigateur"))
        self.address = QLineEdit()
        self.address.setObjectName("address")
        self.address.setPlaceholderText(L("Rechercher ou saisir une adresse"))
        self.address.returnPressed.connect(lambda: self.go(self.address.text()))
        # Télécharger tout de suite la vidéo affichée (sans quitter la page) ; ▾ pour choisir.
        self.download_button = QPushButton("  " + L("Télécharger"))
        self.download_button.setIcon(glyph_icon("download", "#FFFFFF"))
        self.download_button.setObjectName("primary")
        self.download_button.setToolTip(L("Télécharger la vidéo affichée tout de suite"))
        self.download_button.clicked.connect(lambda: self.ask_download())
        self.download_more = QToolButton()
        self.download_more.setText("▾")
        # Sans cela, Windows dessine une deuxième flèche par-dessus.
        self.download_more.setStyleSheet("QToolButton::menu-indicator { image: none; width: 0; }")
        self.download_more.setToolTip(L("Choisir le format"))
        self.download_more.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        self.download_more.setMenu(self._download_menu(self.download_more))
        for widget in (self.back_button, self.forward_button, self.reload_button, home):
            bar_layout.addWidget(widget)
        bar_layout.addWidget(self.address, 1)
        bar_layout.addWidget(self.download_button)
        bar_layout.addWidget(self.download_more)
        layout.addWidget(bar)
        self.loading = QProgressBar()
        self.loading.setTextVisible(False)
        self.loading.setFixedHeight(2)
        self.loading.setRange(0, 100)
        self.loading.setValue(0)
        layout.addWidget(self.loading)

        # Netflix, Prime Video… : au moment de lire une vidéo verrouillée, on propose le bon endroit.
        self.notice = QFrame()
        self.notice.setObjectName("notice")
        notice = QHBoxLayout(self.notice)
        notice.setContentsMargins(16, 10, 12, 10)
        self.notice_text = QLabel()
        self.notice_text.setWordWrap(True)
        self.notice_button = QPushButton(L("Regarder dans mon navigateur"))
        self.notice_button.setObjectName("primary")
        self.notice_button.clicked.connect(lambda: open_outside(self.view.url().toString()))
        notice.addWidget(self.notice_text, 1)
        notice.addWidget(self.notice_button)
        self.notice.hide()
        layout.addWidget(self.notice)

        self.back_button.clicked.connect(lambda: self.view.back())
        self.forward_button.clicked.connect(lambda: self.view.forward())
        self.reload_button.clicked.connect(lambda: self.view.reload())
        home.clicked.connect(self.go_home)
        holder = QWidget()
        holder_layout = QVBoxLayout(holder)
        holder_layout.setContentsMargins(0, 0, 0, 0)
        self.pages = QStackedWidget()
        self.start = _StartPage(self)
        self.pages.addWidget(self.start)
        holder_layout.addWidget(self.pages)
        layout.addWidget(holder, 1)
        self.holder = holder

        # En bas : la file d'attente, et l'analyse de la page affichée.
        self.foot = QWidget()
        self.foot.setObjectName("browserFoot")
        foot = QHBoxLayout(self.foot)
        foot.setContentsMargins(16, 6, 10, 6)
        self.foot_text = QLabel()
        self.foot_text.setObjectName("subtitle")
        self.queue_button = QPushButton(L("Voir la file"))
        self.queue_button.clicked.connect(lambda: window.open_page("download"))
        self.analyze_button = QPushButton("  " + L("Analyser cette page"))
        self.analyze_button.setObjectName("primary")
        self.analyze_button.setIcon(glyph_icon("add", "#FFFFFF"))
        self.analyze_button.setToolTip(L("Choisir les épisodes, la qualité, la langue et les sous-titres"))
        self.analyze_button.clicked.connect(lambda: self.choose())
        foot.addWidget(self.foot_text, 1)
        foot.addWidget(self.queue_button)
        foot.addWidget(self.analyze_button)
        layout.addWidget(self.foot)
        self._queue = 0

        # Bouton magique des reels, posé sur le bord droit de la page.
        self.reels = QWidget(holder)
        reels = QVBoxLayout(self.reels)
        reels.setContentsMargins(0, 0, 0, 0)
        reels.setSpacing(10)
        accent = theme.accent()
        self.reel_prev = self._round_button("up", L("Reel précédent"), 38, DARK)
        self.reel_next = self._round_button("magic", L("Reel suivant"), 54, accent)
        self.reel_loop = self._round_button("infinity", L("Enchaîner les reels automatiquement"), 38, DARK)
        self.reel_ads_button = self._round_button("block", L("Ignorer les publicités et vidéos de vente"), 38, DARK)
        self.reel_ads_button.clicked.connect(lambda: self.set_reel_ads(not self.reel_ads))
        for button in (self.reel_prev, self.reel_next, self.reel_loop, self.reel_ads_button):
            reels.addWidget(button, 0, Qt.AlignmentFlag.AlignHCenter)
        self.reel_prev.clicked.connect(lambda: self.reel_step(-1))
        self.reel_next.clicked.connect(lambda: self.reel_step(1))
        self.reel_loop.clicked.connect(lambda: self.set_reel_auto(not self.reel_auto))
        self._paint_loop()
        self.reels.hide()

        # Bouton flottant « télécharger » sur la vidéo (comme sur iPhone) : un clic, et c'est parti.
        self.float_download = QToolButton(holder)
        self.float_download.setText(theme.ICON["download"])
        self.float_download.setFont(theme.icon_font(24))
        self.float_download.setFixedSize(58, 58)
        self.float_download.setCursor(Qt.CursorShape.PointingHandCursor)
        self.float_download.setToolTip(L("Télécharger cette vidéo (clic droit : choisir le format)"))
        self.float_download.clicked.connect(lambda: self.ask_download())
        self.float_download.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.float_download.customContextMenuRequested.connect(
            lambda point: self._download_menu(self.float_download).exec(self.float_download.mapToGlobal(point)))
        self._float_state = ""
        self._paint_float(None)
        self.float_download.hide()
        self.tracked = {}          # téléchargements lancés d'ici : numéro -> relevés où il manque
        window.engine.jobs_changed.connect(self._jobs)
        holder.resizeEvent = self._holder_resized

        self.tabs = []
        self._sleep = QTimer(self)
        self._sleep.setInterval(60_000)
        self._sleep.timeout.connect(self._freeze_hidden)
        self._sleep.start()
        for keys, action in (("Ctrl+T", lambda: self.new_tab()), ("Ctrl+W", lambda: self.close_tab(self.bar.currentIndex())),
                             ("Ctrl+L", self._focus_address), ("Ctrl+R", lambda: self.view.reload()), ("F5", lambda: self.view.reload()),
                             ("Ctrl+Tab", lambda: self._cycle(1)), ("Ctrl+Shift+Tab", lambda: self._cycle(-1))):
            shortcut = QShortcut(QKeySequence(keys), self)
            shortcut.setContext(Qt.ShortcutContext.WidgetWithChildrenShortcut)
            shortcut.activated.connect(action)
        self._restore()

    # -- onglets ----------------------------------------------------------

    @property
    def tab(self):
        index = self.bar.currentIndex()
        return self.tabs[index] if 0 <= index < len(self.tabs) else self.tabs[0]

    @property
    def view(self):
        return self.tab.view

    def _find(self, view):
        return next((i for i, tab in enumerate(self.tabs) if tab.view is view), -1)

    def new_tab(self, url=None, activate=True, start=True, title=""):
        """Nouvel onglet ; avec `url` et sans l'activer, la page n'est chargée que lorsqu'on l'ouvre."""
        tab = _Tab(None, None if activate else url, title)
        tab.blank = start and not url
        tab.view = self._qt_view(tab)
        self.pages.addWidget(tab.view)
        self.tabs.append(tab)
        index = self.bar.add(title or L("Nouvel onglet"))
        if activate:
            self.bar.setCurrentIndex(index)
            if url:
                self.load(url)
        self._show_current()
        return tab

    def _qt_view(self, tab):
        """Page ordinaire (Chromium de Qt)."""
        view = QWebEngineView()
        page = _Page(self, view)
        view.setPage(page)
        page.setBackgroundColor(QColor(theme.colors()["bg"]))
        settings = page.settings()
        settings.setAttribute(QWebEngineSettings.WebAttribute.PlaybackRequiresUserGesture, False)
        settings.setAttribute(QWebEngineSettings.WebAttribute.FullScreenSupportEnabled, True)
        settings.setAttribute(QWebEngineSettings.WebAttribute.ScrollAnimatorEnabled, True)      # défilement fluide
        # Pas de fenêtre publicitaire ouverte sans clic.
        settings.setAttribute(QWebEngineSettings.WebAttribute.JavascriptCanOpenWindows, False)
        page.renderProcessTerminated.connect(lambda status, _code, t=tab: self._page_crashed(t, status))
        page.fullScreenRequested.connect(lambda request: [request.accept(), self._full_screen(request.toggleOn())])
        page.windowCloseRequested.connect(lambda v=view: self.close_tab(self._find(v)))
        view.urlChanged.connect(lambda new, t=tab: self._url_changed(new, t))
        view.titleChanged.connect(lambda text, t=tab: self._titled(t, text))
        view.iconChanged.connect(lambda icon, t=tab: self._iconed(t, icon))
        view.loadStarted.connect(lambda t=tab: setattr(t, "probed", 0))
        view.loadProgress.connect(lambda value, t=tab: self._progress(t, value))
        view.loadFinished.connect(lambda _ok, t=tab: self._loaded(t))
        return view

    def _edge_view(self, tab):
        """Abonnement : la page est affichée par Edge, qui sait lire ses vidéos."""
        view = edge.EdgeView(self.edge_folder, i18n.code())
        view.urlChanged.connect(lambda new, t=tab: self._url_changed(new, t))
        view.titleChanged.connect(lambda text, t=tab: self._titled(t, text))
        view.loadProgress.connect(lambda value, t=tab: self._progress(t, value))
        view.loadFinished.connect(lambda _ok, t=tab: self._loaded(t))
        view.fullScreen.connect(self._full_screen)
        view.failed.connect(lambda _error, t=tab: self._edge_failed(t))
        return view

    def _edge_failed(self, tab):
        """Edge n'a pas pu s'ouvrir : la page reste utilisable dans le navigateur habituel, avec l'ancien message."""
        if tab in self.tabs and tab.edge:
            url = tab.view.url().toString()
            self.edge_broken = True
            self._use(tab, False)
            tab.view.setUrl(QUrl(url))
            self._show_current()

    edge_broken = False

    def _use(self, tab, with_edge):
        """Change le moteur d'un onglet sans changer l'onglet."""
        if tab.edge == with_edge:
            return
        old, tab.edge = tab.view, with_edge
        tab.view = self._edge_view(tab) if with_edge else self._qt_view(tab)
        tab.color, tab.probed = None, 0
        self.pages.addWidget(tab.view)
        self._drop(old)

    def _drop(self, view):
        self.pages.removeWidget(view)
        view.hide()
        if isinstance(view, edge.EdgeView):
            view.close_view()
        else:
            page = view.page()
            view.setPage(None)
            page.deleteLater()
        view.deleteLater()

    def _open_in(self, tab, url):
        """Ouvre une adresse avec le bon moteur : Edge pour les abonnements, le navigateur habituel pour le reste."""
        self._use(tab, bool(service_for(url)) and edge.available() and not self.edge_broken)
        tab.view.setUrl(QUrl(url))

    def close_tab(self, index):
        if not 0 <= index < len(self.tabs):
            return
        tab = self.tabs.pop(index)
        self.bar.blockSignals(True)
        self.bar.removeTab(index)
        self.bar.blockSignals(False)
        self._drop(tab.view)
        if not self.tabs:
            self.new_tab()
        self._tab_changed(self.bar.currentIndex())

    def _cycle(self, step):
        self.bar.setCurrentIndex((self.bar.currentIndex() + step) % len(self.tabs))

    def _tab_changed(self, _index):
        if not self.tabs or not 0 <= self.bar.currentIndex() < len(self.tabs):
            return
        tab = self.tab
        if tab.pending:
            url, tab.pending = tab.pending, None
            tab.blank = False
            self._open_in(tab, url)
        self._show_current()

    def _show_current(self):
        """Affiche la page (ou la page de départ) de l'onglet, et met la barre d'outils à jour."""
        tab = self.tab
        self.pages.setCurrentWidget(self.start if tab.blank else tab.view)
        self.loading.setValue(0)
        self._refresh_bar(tab)

    def _titled(self, tab, text):
        tab.title = text
        index = self._find(tab.view)
        if index >= 0 and not tab.blank:
            self.bar.setTabText(index, (text or L("Nouvel onglet"))[:40].replace("&", "&&"))
            self.bar.setTabToolTip(index, text)

    def _iconed(self, tab, icon):
        index = self._find(tab.view)
        if index >= 0:
            self.bar.setTabIcon(index, icon)

    def _freeze_hidden(self):
        now = time.monotonic()
        for tab in self.tabs:
            page = tab.view.page()
            if page is None:             # Edge gère lui-même ses pages cachées
                continue
            if tab.view.isVisible() or page.recentlyAudible() or tab.blank or tab.pending:
                tab.hidden_since = now
            elif now - getattr(tab, "hidden_since", now) > self.FREEZE_AFTER \
                    and page.lifecycleState() == QWebEnginePage.LifecycleState.Active:
                page.setLifecycleState(QWebEnginePage.LifecycleState.Frozen)

    def _restore(self):
        """Les onglets de la dernière fois, sans rien charger : la page n'est lue que si on l'ouvre."""
        saved = QSettings().value("browserTabs", []) or []
        if isinstance(saved, str):
            saved = [saved]
        for line in saved[:12]:
            url, _, title = str(line).partition("\t")
            if url.startswith("http"):
                self.new_tab(url, activate=False, title=title[:40])
        self.new_tab()

    def _save_tabs(self):
        lines = []
        for tab in self.tabs:
            url = tab.pending or tab.view.url().toString()
            if url.startswith("http") and not tab.blank:
                lines.append(f"{url}\t{tab.title}")
            elif tab.pending:
                lines.append(f"{tab.pending}\t{tab.title}")
        QSettings().setValue("browserTabs", lines[-12:])

    def _focus_address(self):
        self.address.setFocus()
        self.address.selectAll()

    def _full_screen(self, on):
        """Vidéo en plein écran : la page prend toute la fenêtre, puis tout l'écran."""
        for widget in (self.bar.parentWidget(), self.address.parentWidget(), self.loading, self.foot):
            widget.setVisible(not on)
        self.window_.browser_full_screen(on)

    def _round_button(self, glyph, tip, side, background):
        button = QToolButton()
        button.setText(theme.ICON[glyph])
        button.setFont(theme.icon_font(int(side * 0.42)))
        button.setToolTip(tip)
        button.setFixedSize(side, side)
        button.setCursor(Qt.CursorShape.PointingHandCursor)
        button.setStyleSheet(f"QToolButton {{ background:{background}; color:white; border-radius:{side // 2}px; }}")
        return button

    def _holder_resized(self, event):
        self.float_download.move(18, self.holder.height() // 2 + 40)
        self.reels.adjustSize()
        self.reels.move(self.holder.width() - self.reels.width() - 12, (self.holder.height() - self.reels.height()) // 2)
        QWidget.resizeEvent(self.holder, event)

    # -- navigation -------------------------------------------------------

    def load(self, url):
        self.tab.blank = False
        self.tab.pending = None
        self._open_in(self.tab, url)
        self._show_current()

    def go_home(self):
        self.tab.blank = True
        self._use(self.tab, False)       # une vidéo d'abonnement ne continue pas toute seule derrière l'accueil
        self.view.stop()
        index = self.bar.currentIndex()
        self.bar.setTabText(index, L("Nouvel onglet"))
        self.bar.setTabIcon(index, QIcon())
        self.start.search.clear()
        self._show_current()

    def go(self, text):
        text = text.strip()
        if not text:
            return
        if " " in text or ("." not in text and not text.startswith("http")):
            url = "https://www.google.com/search?q=" + QUrl.toPercentEncoding(text).data().decode()
        elif not text.startswith(("http://", "https://")):
            url = "https://" + text
        else:
            url = text
        self.load(url)

    def _url_changed(self, url, tab):
        text = url.toString()
        if tab not in self.tabs:
            return
        if not tab.edge and service_for(text) and edge.available() and not self.edge_broken:
            # Un lien a mené vers un abonnement : la même page, avec le moteur qui sait la lire.
            QTimer.singleShot(0, lambda: tab in self.tabs and not tab.edge and [self._open_in(tab, text), self._show_current()])
            return
        if text.startswith("http"):
            if tab.blank:
                tab.blank = False
                if tab is self.tab:
                    self.pages.setCurrentWidget(tab.view)
            self._probe_background(tab)
        if tab is self.tab:
            self._refresh_bar(tab)
            self._restore_reels()

    def _refresh_bar(self, tab):
        text = "" if tab.blank else tab.view.url().toString()
        if not self.address.hasFocus():
            self.address.setText(text)
        if tab.edge:
            back, ahead = tab.view.can(True), tab.view.can(False)
        else:
            history = tab.view.history()
            back, ahead = history.canGoBack(), history.canGoForward()
        self.back_button.setEnabled(not tab.blank and back)
        self.forward_button.setEnabled(not tab.blank and ahead)
        self.reload_button.setEnabled(not tab.blank)
        service = service_for(text) if text else None
        if service:
            self.notice_text.setText(L("{name} verrouille ses vidéos : si celle-ci ne démarre pas, regardez-la dans votre navigateur. "
                                       "Il faudra peut-être vous y connecter aussi.",
                                       name=service[0]))
        self.notice.setVisible(bool(service) and not tab.edge and is_watch_page(text))
        self._show_over(self.reels, bool(text) and self.is_reel_site(text))
        self._show_over(self.float_download, bool(text) and self.is_video_site(text))
        for button in (self.download_button, self.download_more):
            button.setEnabled(bool(text))
            button.setVisible(not service)
        self.analyze_button.setEnabled(bool(text))
        self.analyze_button.setVisible(not service)
        self._paint_foot(service)

    def _paint_foot(self, service=None):
        if service:
            text = L("{name} : à regarder ici. Ses vidéos sont verrouillées et ne se téléchargent pas.", name=service[0])
        else:
            text = L("{n} vidéo(s) dans la file d'attente", n=self._queue)
        self.foot_text.setText(text)

    def choose(self):
        """Fenêtre de choix pour la vidéo ou la liste affichée."""
        from .chooser import ChooserDialog

        def go(url):
            self._write_cookies()
            ChooserDialog(self.window_, url).open()
        self._probe(go)

    @staticmethod
    def _show_over(widget, wanted):
        """Montre ou cache un bouton posé sur la page, seulement quand ça change : le redessiner à
        chaque nouvelle adresse (un fil de reels en change sans arrêt) faisait scintiller la page."""
        if wanted == widget.isHidden():
            widget.setVisible(wanted)
            if wanted:
                widget.raise_()

    def _progress(self, tab, value):
        # La couleur de la page est relue deux fois pendant le chargement, sans attendre la fin.
        for step, limit in ((1, 30), (2, 70)):
            if value >= limit and tab.probed < step:
                tab.probed = step
                self._probe_background(tab)
        if tab is self.tab:
            self.loading.setValue(value if value < 100 else 0)

    def _probe_background(self, tab):
        """Donne au moteur la couleur de fond de la page. Sans cela, la partie pas encore dessinée d'une page
        sombre apparaît en blanc quand on défile vite : ce sont ces éclairs que l'on voyait."""
        def got(value):
            numbers = [float(n) for n in re.findall(r"[0-9.]+", value or "")][:3]
            color = QColor(*(int(n) for n in numbers)) if len(numbers) == 3 else QColor("white")
            if tab in self.tabs and color.isValid() and color != tab.color:
                tab.color = color
                tab.view.page().setBackgroundColor(color)
        if tab.view.page():
            tab.view.page().runJavaScript(BACKGROUND, 0, got)

    def _page_crashed(self, tab, status):
        """Page plantée (souvent la mémoire) : rechargée toute seule, sans boucler."""
        if status == QWebEnginePage.RenderProcessTerminationStatus.NormalTerminationStatus:
            return
        now = time.time()
        tab.crashes = [t for t in tab.crashes if now - t < 60] + [now]
        if len(tab.crashes) <= 3:
            QTimer.singleShot(500, lambda: tab in self.tabs and tab.view.reload())
        else:
            self.window_.toast(L("Cette page plante souvent : essayez de la recharger plus tard."))

    def _loaded(self, tab):
        if tab not in self.tabs:
            return
        self._probe_background(tab)
        address = tab.view.url().toString()
        if address.startswith("http") and not tab.blank:
            self.history.add(address, tab.title)
        if tab is self.tab:
            self.loading.setValue(0)
            self._url_changed(tab.view.url(), tab)
        self._write_cookies()

    @staticmethod
    def is_video_site(address):
        host = (QUrl(address).host() or "").lower()
        sites = ("youtube.com", "youtu.be", "facebook.com", "fb.watch", "instagram.com", "tiktok.com", "x.com",
                 "twitter.com", "threads.net", "threads.com", "vimeo.com", "dailymotion.com", "snapchat.com",
                 "kwai.com", "likee.video", "twitch.tv", "reddit.com", "bilibili.com", "rumble.com")
        return any(host == site or host.endswith("." + site) for site in sites) or "pinterest." in host

    @staticmethod
    def is_reel_site(address):
        url = QUrl(address)
        host = (url.host() or "").lower()
        sites = ("facebook.com", "fb.watch", "instagram.com", "tiktok.com", "snapchat.com", "threads.net", "threads.com",
                 "x.com", "twitter.com", "kwai.com", "likee.video")
        if any(host == site or host.endswith("." + site) for site in sites) or "pinterest." in host:
            return True
        return "youtube.com" in host and url.path().startswith("/shorts")

    # -- téléchargement ---------------------------------------------------

    def _download_menu(self, parent):
        menu = QMenu(parent)
        default_quality = QSettings().value("defaultQuality", "1080p")
        menu.addAction(L("Vidéo · qualité par défaut ({quality})", quality=default_quality)).triggered.connect(
            lambda: self.direct_download("video", default_quality))
        menu.addAction(L("Vidéo · meilleure qualité")).triggered.connect(lambda: self.direct_download("video", "Meilleure"))
        menu.addAction(L("Vidéo · 720p (plus léger)")).triggered.connect(lambda: self.direct_download("video", "720p"))
        menu.addAction(L("Son seul")).triggered.connect(lambda: self.direct_download("audio", None))
        menu.addSeparator()
        menu.addAction(L("Choisir épisodes, codec, langue et sous-titres…")).triggered.connect(lambda: self.choose())
        menu.addAction(L("Ouvrir dans Télécharger pour choisir…")).triggered.connect(self._download)
        return menu

    def _probe(self, callback):
        fallback = self.view.url().toString()

        def got(result):
            callback(result if isinstance(result, str) and result.startswith("http") else fallback)
        self.view.page().runJavaScript(PROBE, 0, got)

    def ask_download(self):
        """Vidéo ou son ? (sauf si la question a été coupée)"""
        from .format import FormatDialog, asks
        if not asks():
            self.direct_download()
            return
        title = self.view.title() or ""
        # L'adresse est relevée au clic : dans un fil de reels, la page a pu avancer pendant la question.
        self._probe(lambda url: FormatDialog(self.window_, url, title, lambda media, quality: self.direct_download(media, quality, url)).open())

    def direct_download(self, media=None, quality=None, url=None):
        """Télécharge la vidéo affichée sans quitter le navigateur."""
        media = media or QSettings().value("defaultMedia", "video")
        if media == "video" and quality is None:
            quality = QSettings().value("defaultQuality", "1080p")

        def go(url):
            self._write_cookies()

            def queued(result):
                ids = result.get("ids") or []
                if result.get("error") or not ids:
                    self.window_.toast(L("Téléchargement impossible."))
                    self._paint_float(None)
                    return
                self.tracked.update(dict.fromkeys(ids, 0))
            self._paint_float(0.0)
            self.window_.engine.download(url, media, quality if media == "video" else None, callback=queued)
            self.window_.toast(L("Téléchargement lancé : vous pouvez continuer à naviguer."))
        if url:
            go(url)
        else:
            self._probe(go)

    def _download(self):
        def go(url):
            self._write_cookies()
            self.window_.open_download(url)
        self._probe(go)

    def _jobs(self, jobs):
        """Progression des téléchargements lancés d'ici, sur le bouton flottant."""
        waiting = sum(1 for job in jobs if job.get("active") or job.get("status") == "paused")
        if waiting != self._queue:
            self._queue = waiting
            if not self.tab.edge:
                self._paint_foot()
        if not self.tracked:
            return
        known = {job.get("id"): job for job in jobs}
        for ident in list(self.tracked):
            job = known.get(ident)
            if job is None and self.tracked[ident] < 3:
                self.tracked[ident] += 1      # pas encore dans la file (relevé parti juste avant)
                continue
            if job and (job.get("active") or job.get("status") == "paused"):
                continue
            # Terminé, échoué ou retiré de la file : le message de fin est affiché par la fenêtre.
            if job and job.get("status") == "skipped":
                self.window_.toast(job.get("message") or L("Déjà téléchargé."))
            self.tracked.pop(ident, None)
        running = [known[ident] for ident in self.tracked if ident in known]
        if running:
            self._paint_float(sum(float(job.get("fraction") or 0) for job in running) / len(running))
        elif not self.tracked:
            self._paint_float(None)

    def _paint_float(self, fraction):
        accent = theme.accent()
        state = f"{accent}|{'' if fraction is None else int(fraction * 100)}"
        if state == self._float_state:
            return
        self._float_state = state
        if fraction is None:
            self.float_download.setText(theme.ICON["download"])
            self.float_download.setFont(theme.icon_font(24))
        else:
            self.float_download.setText(f"{int(fraction * 100)}%")
            font = self.float_download.font()
            font.setFamilies(["Segoe UI Variable", "Segoe UI"])
            font.setPixelSize(15)
            font.setBold(True)
            self.float_download.setFont(font)
        self.float_download.setStyleSheet(
            f"QToolButton {{ background:{accent}; color:white; border-radius:29px; border:2px solid rgba(255,255,255,0.35); }}"
            f"QToolButton:hover {{ border:2px solid white; }}")

    # -- bouton magique ---------------------------------------------------

    def _run_reel(self, direction, auto="null", ads="null"):
        if not self.reel_js:
            return
        script = self.reel_js.replace("__DIR__", str(direction)).replace("__AUTO__", auto).replace("__ADS__", ads)
        self.view.page().runJavaScript(script, 0)

    def _restore_reels(self):
        """Page de reels sans le script : il est remis (réglages, et relance d'une page restée noire)."""
        if not self.reel_js or not self.is_reel_site(self.view.url().toString()):
            return
        script = (self.reel_js.replace("__DIR__", "0").replace("__AUTO__", "true" if self.reel_auto else "false")
                  .replace("__ADS__", "true" if self.reel_ads else "false"))
        self.view.page().runJavaScript(
            "if(!(window.__cinevoReels&&window.__cinevoReels.version===6)){" + script + "}", 0)

    def reel_step(self, direction):
        self._run_reel(direction)

    def set_reel_auto(self, on):
        self.reel_auto = on
        QSettings().setValue("reelAuto", on)
        self._run_reel(0, "true" if on else "false")
        self._paint_loop()

    def _paint_loop(self):
        for button, on in ((self.reel_loop, self.reel_auto), (self.reel_ads_button, self.reel_ads)):
            background = theme.accent() if on else DARK
            button.setStyleSheet(f"QToolButton {{ background:{background}; color:white; border-radius:19px; }}")

    def set_reel_ads(self, on):
        """Pubs et vidéos de vente ignorées automatiquement dans les reels."""
        self.reel_ads = on
        QSettings().setValue("reelSkipAds", on)
        self._run_reel(0, "null", "true" if on else "false")
        self._paint_loop()

    # -- connexions partagées avec le moteur ------------------------------

    def _key(self, cookie):
        return (bytes(cookie.domain().encode()), bytes(cookie.name()), bytes(cookie.path().encode()))

    def _cookie_added(self, cookie):
        self.cookies[self._key(cookie)] = cookie

    def _cookie_removed(self, cookie):
        self.cookies.pop(self._key(cookie), None)

    def _cookies_allowed(self):
        settings = getattr(self.window_, "settings_page", None)
        return bool(settings and settings.toggles["use_browser_cookies"].isChecked())

    def _remove_cookie_file(self):
        from ..engine import data_dir
        try:
            os.remove(os.path.join(data_dir(), "cookies.txt"))
        except OSError:
            pass

    def _write_cookies(self):
        """Fichier cookies.txt (format Netscape) lu par yt-dlp quand « Utiliser mes connexions » est activé."""
        from ..engine import data_dir
        target = os.path.join(data_dir(), "cookies.txt")
        if not self._cookies_allowed():
            self._remove_cookie_file()
            return
        current = (self.view.url().host() or "").lower()
        lines = ["# Netscape HTTP Cookie File", "# Cinevo pour Windows"]
        now = int(time.time())
        for cookie in self.cookies.values():
            domain = cookie.domain()
            # Sécurité : seules les connexions des sites de vidéos sont données au moteur
            # (et celles du site affiché), pas celles de tout ce qui a été visité.
            bare = domain.lstrip(".").lower()
            # Les connexions des abonnements ne servent à aucun téléchargement : elles restent dans le navigateur.
            if service_for("https://" + bare):
                continue
            if not domain or not (media_domain(domain) or current == bare or current.endswith("." + bare)):
                continue
            expiry = int(cookie.expirationDate().toSecsSinceEpoch()) if not cookie.isSessionCookie() else now + 86400 * 30
            name = bytes(cookie.name()).decode("utf-8", "replace")
            value = bytes(cookie.value()).decode("utf-8", "replace")
            flag = "TRUE" if domain.startswith(".") else "FALSE"
            secure = "TRUE" if cookie.isSecure() else "FALSE"
            lines.append("\t".join([domain, flag, cookie.path() or "/", secure, str(expiry), name, value]))
        try:
            os.makedirs(data_dir(), exist_ok=True)
            with open(target, "w", encoding="utf-8") as handle:
                handle.write("\n".join(lines) + "\n")
        except OSError:
            pass

    def accounts(self):
        """[(nom, connecté ?)] d'après les cookies de connexion de chaque site."""
        result = []
        for name, domains, keys in ACCOUNTS:
            connected = False
            for cookie in self.cookies.values():
                domain = cookie.domain().lstrip(".").lower()
                if any(domain == d or domain.endswith("." + d) for d in domains) and \
                        bytes(cookie.name()).decode("utf-8", "replace") in keys:
                    connected = True
                    break
            result.append((name, connected))
        return result

    def sign_out(self, name):
        """Déconnecte un seul site (ses cookies sont effacés du navigateur et du moteur)."""
        domains = next((d for n, d, _k in ACCOUNTS if n == name), ())
        store = self.profile.cookieStore()
        for key, cookie in list(self.cookies.items()):
            domain = cookie.domain().lstrip(".").lower()
            if any(domain == d or domain.endswith("." + d) for d in domains):
                store.deleteCookie(cookie)
                self.cookies.pop(key, None)
        self._write_cookies()

    def forget_cookies(self):
        self.profile.cookieStore().deleteAllCookies()
        self.cookies.clear()
        self._write_cookies()
        live = [tab for tab in self.tabs if tab.edge]
        for tab in live:
            tab.view.forget()
        if not live:
            shutil.rmtree(self.edge_folder, ignore_errors=True)

    def release(self):
        """Ferme la page avant son profil (sinon Chromium se plaint à la fermeture)."""
        self._remove_cookie_file()       # rien ne reste en clair quand Cinevo est fermé
        self._save_tabs()
        self._sleep.stop()
        for tab in self.tabs:
            if tab.edge:
                tab.view.close_view()
                continue
            page = tab.view.page()
            tab.view.setPage(None)
            page.deleteLater()
