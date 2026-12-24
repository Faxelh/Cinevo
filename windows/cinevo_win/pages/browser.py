"""Navigateur intégré (Chromium) : sites favoris, téléchargement de la vidéo affichée, connexions
gardées (et partagées avec le moteur pour les vidéos réservées aux comptes connectés), et bouton
magique des reels (suivant / précédent / enchaînement automatique) sur Facebook, Instagram et
YouTube Shorts."""

import os
import time

from PySide6.QtCore import QSettings, Qt, QTimer, QUrl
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


class _Page(QWebEnginePage):
    """Les liens « nouvel onglet » (connexion Facebook, liens de YouTube…) s'ouvrent dans la page."""

    def createWindow(self, _kind):
        return self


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
        # Télécharger tout de suite la vidéo affichée (sans quitter la page) ; ▾ pour choisir.
        self.download_button = QPushButton("  " + L("Télécharger"))
        self.download_button.setIcon(glyph_icon("download", "#FFFFFF"))
        self.download_button.setObjectName("primary")
        self.download_button.setToolTip(L("Télécharger la vidéo affichée tout de suite"))
        self.download_button.clicked.connect(lambda: self.direct_download())
        self.download_more = QToolButton()
        self.download_more.setText("▾")
        self.download_more.setToolTip(L("Choisir le format"))
        self.download_more.setPopupMode(QToolButton.ToolButtonPopupMode.InstantPopup)
        self.download_more.setMenu(self._download_menu(self.download_more))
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
        bar_layout.addWidget(self.download_more)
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
        page = _Page(self.profile, self.view)
        self.view.setPage(page)
        settings = page.settings()
        settings.setAttribute(QWebEngineSettings.WebAttribute.PlaybackRequiresUserGesture, False)
        settings.setAttribute(QWebEngineSettings.WebAttribute.FullScreenSupportEnabled, True)
        # Pas de fenêtre publicitaire ouverte sans clic.
        settings.setAttribute(QWebEngineSettings.WebAttribute.JavascriptCanOpenWindows, False)
        page.renderProcessTerminated.connect(self._page_crashed)
        self.crashes = []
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

        # Bouton flottant « télécharger » sur la vidéo (comme sur iPhone) : un clic, et c'est parti.
        self.float_download = QToolButton(holder)
        self.float_download.setText(theme.ICON["download"])
        self.float_download.setFont(theme.icon_font(24))
        self.float_download.setFixedSize(58, 58)
        self.float_download.setCursor(Qt.CursorShape.PointingHandCursor)
        self.float_download.setToolTip(L("Télécharger cette vidéo (clic droit : choisir le format)"))
        self.float_download.clicked.connect(lambda: self.direct_download())
        self.float_download.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.float_download.customContextMenuRequested.connect(
            lambda point: self._download_menu(self.float_download).exec(self.float_download.mapToGlobal(point)))
        self._paint_float(None)
        self.float_download.hide()
        self.tracked = {}          # téléchargements lancés d'ici : numéro -> relevés où il manque
        window.engine.jobs_changed.connect(self._jobs)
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
        self.float_download.move(18, self.holder.height() // 2 + 40)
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
        self.float_download.setVisible(self.is_video_site(text))
        self.float_download.raise_()
        if self.is_reel_site(text) and (self.reel_auto or self.reel_ads):
            self._run_reel(0, "true" if self.reel_auto else "null", "true" if self.reel_ads else "null")

    def _page_crashed(self, status, _code):
        """Page plantée (souvent la mémoire) : rechargée toute seule, sans boucler."""
        if status == QWebEnginePage.RenderProcessTerminationStatus.NormalTerminationStatus:
            return
        now = time.time()
        self.crashes = [t for t in self.crashes if now - t < 60] + [now]
        if len(self.crashes) <= 3:
            QTimer.singleShot(500, self.view.reload)
        else:
            self.window_.toast(L("Cette page plante souvent : essayez de la recharger plus tard."))

    def _loaded(self, _ok):
        self._url_changed(self.view.url())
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
        menu.addAction(L("Ouvrir dans Télécharger pour choisir…")).triggered.connect(self._download)
        return menu

    def _probe(self, callback):
        fallback = self.view.url().toString()

        def got(result):
            callback(result if isinstance(result, str) and result.startswith("http") else fallback)
        self.view.page().runJavaScript(PROBE, 0, got)

    def direct_download(self, media=None, quality=None):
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
        self._probe(go)

    def _download(self):
        def go(url):
            self._write_cookies()
            self.window_.open_download(url)
        self._probe(go)

    def _jobs(self, jobs):
        """Progression des téléchargements lancés d'ici, sur le bouton flottant."""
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

    def release(self):
        """Ferme la page avant son profil (sinon Chromium se plaint à la fermeture)."""
        self._remove_cookie_file()       # rien ne reste en clair quand Cinevo est fermé
        page = self.view.page()
        self.view.setPage(None)
        page.deleteLater()
