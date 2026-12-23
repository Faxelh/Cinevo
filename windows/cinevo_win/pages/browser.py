"""Navigateur intégré (Chromium) : sites favoris, téléchargement de la vidéo affichée, connexions
gardées (et partagées avec le moteur pour les vidéos réservées aux comptes connectés), et bouton
magique des reels (suivant / précédent / enchaînement automatique) sur Facebook, Instagram et
YouTube Shorts."""

import os
import time

from PySide6.QtCore import QSettings, Qt, QUrl
from PySide6.QtWebEngineCore import QWebEnginePage, QWebEngineProfile, QWebEngineSettings
from PySide6.QtWebEngineWidgets import QWebEngineView
from PySide6.QtWidgets import (QHBoxLayout, QLineEdit, QMenu, QPushButton, QToolButton, QVBoxLayout,
                               QWidget)

from .. import theme
from ..i18n import L
from ..util import glyph_icon, icon_button

SITES = [("YouTube", "https://m.youtube.com"), ("Facebook", "https://www.facebook.com"),
         ("TikTok", "https://www.tiktok.com"), ("Instagram", "https://www.instagram.com"),
         ("X", "https://x.com"), ("Threads", "https://www.threads.net"), ("Vimeo", "https://vimeo.com"),
         ("Dailymotion", "https://www.dailymotion.com"), ("Pinterest", "https://www.pinterest.com")]

# Adresse du reel / de la vidéo visible plutôt que celle du fil (la même idée que sur iPhone).
PROBE = """(function(){try{var vs=[].slice.call(document.querySelectorAll('video'));var best=null,score=0;
vs.forEach(function(v){var r=v.getBoundingClientRect(),w=Math.max(0,Math.min(r.right,innerWidth)-Math.max(r.left,0)),
h=Math.max(0,Math.min(r.bottom,innerHeight)-Math.max(r.top,0)),s=w*h+(!v.paused?1e8:0);if(w*h>0&&s>score){score=s;best=v;}});
if(best){var n=best;for(var i=0;i<8&&n;i++,n=n.parentElement){var a=n.querySelector&&n.querySelector(
'a[href*="/reel/"],a[href*="/reels/"],a[href*="/videos/"],a[href*="/status/"],a[href*="/video/"],a[href*="/p/"]');
if(a)return a.href;}}return location.href;}catch(e){return location.href;}})()"""


def _reel_script():
    path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "reel.js")
    try:
        with open(path, encoding="utf-8") as handle:
            return handle.read()
    except OSError:
        return ""


class BrowserPage(QWidget):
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
        self.cookies = {}
        store = self.profile.cookieStore()
        store.cookieAdded.connect(self._cookie_added)
        store.cookieRemoved.connect(self._cookie_removed)
        store.loadAllCookies()

        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)
        bar = QWidget()
        bar_layout = QHBoxLayout(bar)
        bar_layout.setContentsMargins(10, 8, 10, 6)
        self.back_button = icon_button("back", L("Précédent"))
        self.forward_button = icon_button("forward", L("Suivant"))
        self.reload_button = icon_button("refresh", L("Recharger"))
        home = icon_button("home", L("Accueil du navigateur"))
        self.address = QLineEdit()
        self.address.setPlaceholderText(L("Rechercher ou saisir une adresse"))
        self.address.returnPressed.connect(self._go)
        self.download_button = QPushButton("  " + L("Télécharger"))
        self.download_button.setIcon(glyph_icon("download", "#FFFFFF"))
        self.download_button.setObjectName("primary")
        self.download_button.clicked.connect(self._download)
        sites = QToolButton()
        sites.setText(theme.ICON["globe"])
        sites.setFont(theme.icon_font(18))
        sites.setToolTip(L("Sites favoris"))
        sites.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        menu = QMenu(sites)
        for name, url in SITES:
            menu.addAction(name).triggered.connect(lambda _c=False, u=url: self.load(u))
        sites.setMenu(menu)
        for widget in (self.back_button, self.forward_button, self.reload_button, home):
            bar_layout.addWidget(widget)
        bar_layout.addWidget(self.address, 1)
        bar_layout.addWidget(sites)
        bar_layout.addWidget(self.download_button)
        layout.addWidget(bar)

        chips = QWidget()
        chips_layout = QHBoxLayout(chips)
        chips_layout.setContentsMargins(10, 0, 10, 6)
        for name, url in SITES[:6]:
            chip = QPushButton(name)
            chip.setStyleSheet("padding:4px 12px; border-radius:13px;")
            chip.clicked.connect(lambda _c=False, u=url: self.load(u))
            chips_layout.addWidget(chip)
        chips_layout.addStretch(1)
        layout.addWidget(chips)

        self.view = QWebEngineView()
        page = QWebEnginePage(self.profile, self.view)
        self.view.setPage(page)
        settings = page.settings()
        settings.setAttribute(QWebEngineSettings.WebAttribute.PlaybackRequiresUserGesture, False)
        settings.setAttribute(QWebEngineSettings.WebAttribute.FullScreenSupportEnabled, True)
        page.fullScreenRequested.connect(lambda request: request.accept())
        self.view.urlChanged.connect(self._url_changed)
        self.view.loadFinished.connect(self._loaded)
        self.back_button.clicked.connect(self.view.back)
        self.forward_button.clicked.connect(self.view.forward)
        self.reload_button.clicked.connect(self.view.reload)
        home.clicked.connect(lambda: self.load(QSettings().value("browserHome", "https://m.youtube.com")))
        holder = QWidget()
        holder_layout = QVBoxLayout(holder)
        holder_layout.setContentsMargins(0, 0, 0, 0)
        holder_layout.addWidget(self.view)
        layout.addWidget(holder, 1)
        self.holder = holder

        # Bouton magique des reels, posé sur le bord droit de la page.
        self.reels = QWidget(holder)
        reels = QVBoxLayout(self.reels)
        reels.setContentsMargins(0, 0, 0, 0)
        reels.setSpacing(10)
        accent = theme.accent()
        self.reel_prev = self._round_button("up", L("Reel précédent"), 38, "rgba(0,0,0,0.55)")
        self.reel_next = self._round_button("magic", L("Reel suivant"), 54, accent)
        self.reel_loop = self._round_button("infinity", L("Enchaîner les reels automatiquement"), 38, "rgba(0,0,0,0.55)")
        self.reel_ads_button = self._round_button("block", L("Ignorer les publicités et vidéos de vente"), 38, "rgba(0,0,0,0.55)")
        self.reel_ads_button.clicked.connect(lambda: self.set_reel_ads(not self.reel_ads))
        for button in (self.reel_prev, self.reel_next, self.reel_loop, self.reel_ads_button):
            reels.addWidget(button, 0, Qt.AlignmentFlag.AlignHCenter)
        self.reel_prev.clicked.connect(lambda: self.reel_step(-1))
        self.reel_next.clicked.connect(lambda: self.reel_step(1))
        self.reel_loop.clicked.connect(lambda: self.set_reel_auto(not self.reel_auto))
        self._paint_loop()
        self.reels.hide()
        holder.resizeEvent = self._holder_resized
        self.load(QSettings().value("browserHome", "https://m.youtube.com"))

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
        self.reels.adjustSize()
        self.reels.move(self.holder.width() - self.reels.width() - 12, (self.holder.height() - self.reels.height()) // 2)
        QWidget.resizeEvent(self.holder, event)

    # -- navigation -------------------------------------------------------

    def load(self, url):
        self.view.setUrl(QUrl(url))

    def _go(self):
        text = self.address.text().strip()
        if not text:
            return
        if " " in text or ("." not in text and not text.startswith("http")):
            url = "https://www.google.com/search?q=" + QUrl.toPercentEncoding(text).data().decode()
        elif not text.startswith(("http://", "https://")):
            url = "https://" + text
        else:
            url = text
        self.load(url)

    def _url_changed(self, url):
        text = url.toString()
        if not self.address.hasFocus():
            self.address.setText(text)
        self.back_button.setEnabled(self.view.history().canGoBack())
        self.forward_button.setEnabled(self.view.history().canGoForward())
        self.reels.setVisible(self.is_reel_site(text))
        self.reels.raise_()
        if self.is_reel_site(text) and (self.reel_auto or self.reel_ads):
            self._run_reel(0, "true" if self.reel_auto else "null", "true" if self.reel_ads else "null")

    def _loaded(self, _ok):
        self._url_changed(self.view.url())
        self._write_cookies()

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

    def _download(self):
        fallback = self.view.url().toString()

        def got(result):
            url = result if isinstance(result, str) and result.startswith("http") else fallback
            self._write_cookies()
            self.window_.open_download(url)
        self.view.page().runJavaScript(PROBE, 0, got)

    # -- bouton magique ---------------------------------------------------

    def _run_reel(self, direction, auto="null", ads="null"):
        if not self.reel_js:
            return
        script = self.reel_js.replace("__DIR__", str(direction)).replace("__AUTO__", auto).replace("__ADS__", ads)
        self.view.page().runJavaScript(script, 0)

    def reel_step(self, direction):
        self._run_reel(direction)

    def set_reel_auto(self, on):
        self.reel_auto = on
        QSettings().setValue("reelAuto", on)
        self._run_reel(0, "true" if on else "false")
        self._paint_loop()

    def _paint_loop(self):
        for button, on in ((self.reel_loop, self.reel_auto), (self.reel_ads_button, self.reel_ads)):
            background = theme.accent() if on else "rgba(0,0,0,0.55)"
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

    def _write_cookies(self):
        """Fichier cookies.txt (format Netscape) lu par yt-dlp quand « Utiliser mes connexions » est activé."""
        from ..engine import data_dir
        lines = ["# Netscape HTTP Cookie File", "# Cinevo pour Windows"]
        now = int(time.time())
        for cookie in self.cookies.values():
            domain = cookie.domain()
            if not domain:
                continue
            expiry = int(cookie.expirationDate().toSecsSinceEpoch()) if not cookie.isSessionCookie() else now + 86400 * 30
            name = bytes(cookie.name()).decode("utf-8", "replace")
            value = bytes(cookie.value()).decode("utf-8", "replace")
            flag = "TRUE" if domain.startswith(".") else "FALSE"
            secure = "TRUE" if cookie.isSecure() else "FALSE"
            lines.append("\t".join([domain, flag, cookie.path() or "/", secure, str(expiry), name, value]))
        try:
            os.makedirs(data_dir(), exist_ok=True)
            with open(os.path.join(data_dir(), "cookies.txt"), "w", encoding="utf-8") as handle:
                handle.write("\n".join(lines) + "\n")
        except OSError:
            pass

    def forget_cookies(self):
        self.profile.cookieStore().deleteAllCookies()
        self.cookies.clear()
        self._write_cookies()

    def release(self):
        """Ferme la page avant son profil (sinon Chromium se plaint à la fermeture)."""
        page = self.view.page()
        self.view.setPage(None)
        page.deleteLater()
