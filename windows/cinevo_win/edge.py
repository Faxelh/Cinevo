"""Onglet des abonnements (Netflix, Prime Video…) : la page est affichée par Edge WebView2, fourni avec Windows.

Le navigateur habituel de Cinevo (Qt) ne sait pas lire leurs vidéos protégées ; Edge le peut, officiellement et comme
sur leur site. Rien n'est enregistré ni contourné : c'est leur lecteur, dans la fenêtre de Cinevo."""

import json
import logging
import os
import sys

from PySide6.QtCore import QRect, QTimer, QUrl, Qt, Signal
from PySide6.QtWidgets import QWidget

log = logging.getLogger("cinevo.edge")
_net = None          # espaces de noms .NET, ou False si Edge n'est pas utilisable ici


def _folder():
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    return os.path.join(base, "edge")


def _load():
    global _net
    if _net is None:
        _net = False
        if sys.platform.startswith("win"):
            try:
                import clr
                clr.AddReference("System.Windows.Forms")
                clr.AddReference("System.Drawing")
                clr.AddReference(os.path.join(_folder(), "Microsoft.Web.WebView2.Core.dll"))
                clr.AddReference(os.path.join(_folder(), "Microsoft.Web.WebView2.WinForms.dll"))
                import System
                import System.Windows.Forms as Forms
                from Microsoft.Web.WebView2 import Core, WinForms
                Core.CoreWebView2Environment.SetLoaderDllFolderPath(_folder())
                version = Core.CoreWebView2Environment.GetAvailableBrowserVersionString()
                if version:
                    _net = {"System": System, "Forms": Forms, "WebView2": WinForms.WebView2,
                            "Properties": WinForms.CoreWebView2CreationProperties, "version": str(version)}
            except Exception as error:  # noqa: BLE001 — sans Edge, l'ancien message reste proposé
                log.info("Edge WebView2 indisponible : %s", error)
    return _net


def available():
    return bool(_load())


class EdgeView(QWidget):
    """Les mêmes gestes qu'une page Qt : setUrl, back, forward, reload, stop, url…"""
    urlChanged = Signal(QUrl)
    titleChanged = Signal(str)
    loadProgress = Signal(int)
    loadFinished = Signal(bool)
    fullScreen = Signal(bool)
    message = Signal(str)
    failed = Signal(str)

    def __init__(self, folder, language="fr", parent=None):
        super().__init__(parent)
        self.setAttribute(Qt.WidgetAttribute.WA_NativeWindow)
        self.setAttribute(Qt.WidgetAttribute.WA_DontCreateNativeAncestors)
        self._url, self._wanted, self._core = QUrl(), None, None
        self._form = self._web = None
        self._folder, self._language = folder, language
        self._script = ""

    # -- création : au premier affichage, quand la fenêtre Windows existe vraiment

    def _create(self):
        net = _load()
        if self._web is not None or not net:
            return
        import ctypes
        try:
            forms = net["Forms"]
            self._web = net["WebView2"]()
            properties = net["Properties"]()
            properties.UserDataFolder = self._folder
            properties.Language = self._language
            self._web.CreationProperties = properties
            self._web.Dock = forms.DockStyle.Fill
            self._form = forms.Form()
            self._form.TopLevel = False
            self._form.FormBorderStyle = getattr(forms.FormBorderStyle, "None")
            self._form.ShowInTaskbar = False
            self._form.Controls.Add(self._web)
            handle = int(self._form.Handle.ToInt64())
            user32 = ctypes.windll.user32
            user32.SetParent.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
            user32.SetParent.restype = ctypes.c_void_p
            user32.SetParent(handle, int(self.winId()))
            self._web.CoreWebView2InitializationCompleted += self._ready
            self._fit()
            self._form.Show()
            self._web.EnsureCoreWebView2Async(None)
        except Exception as error:  # noqa: BLE001
            log.exception("Création de l'onglet Edge")
            self.failed.emit(str(error))

    def _guard(action):          # noqa: N805
        """Une erreur dans un événement .NET ne doit jamais fermer Cinevo."""
        def run(self, sender, event):
            try:
                action(self, sender, event)
            except Exception:  # noqa: BLE001
                log.exception("Événement Edge")
        return run

    @_guard
    def _ready(self, _sender, event):
        if not event.IsSuccess:
            self.failed.emit(str(event.InitializationException.Message))
            return
        core = self._core = self._web.CoreWebView2
        core.Settings.IsStatusBarEnabled = False
        core.SourceChanged += self._moved
        core.DocumentTitleChanged += self._titled
        core.NavigationStarting += self._started
        core.NavigationCompleted += self._finished
        core.ContainsFullScreenElementChanged += self._full
        core.WebMessageReceived += self._told
        core.WindowCloseRequested += self._closing
        if self._script:
            core.AddScriptToExecuteOnDocumentCreatedAsync(self._script)
        if self._wanted:
            core.Navigate(self._wanted)

    @_guard
    def _moved(self, _sender, _event):
        self._url = QUrl(str(self._core.Source))
        self.urlChanged.emit(self._url)

    @_guard
    def _titled(self, _sender, _event):
        self.titleChanged.emit(str(self._core.DocumentTitle))

    @_guard
    def _started(self, _sender, _event):
        self.loadProgress.emit(25)

    @_guard
    def _finished(self, _sender, event):
        self.loadProgress.emit(100)
        self.loadFinished.emit(bool(event.IsSuccess))

    @_guard
    def _full(self, _sender, _event):
        self.fullScreen.emit(bool(self._core.ContainsFullScreenElement))

    @_guard
    def _told(self, _sender, event):
        self.message.emit(str(event.WebMessageAsJson))

    @_guard
    def _closing(self, _sender, _event):
        self._core.GoBack()

    # -- taille : en pixels réels, comme Windows

    def _fit(self):
        if self._form is not None:
            ratio = self.devicePixelRatioF()
            self._form.SetBounds(0, 0, max(1, round(self.width() * ratio)), max(1, round(self.height() * ratio)))

    def resizeEvent(self, event):
        super().resizeEvent(event)
        self._fit()

    def showEvent(self, event):
        super().showEvent(event)
        QTimer.singleShot(0, self._shown)

    def _shown(self):
        self._create()
        self._fit()

    # -- gestes

    def setUrl(self, url):
        self._wanted = url.toString() if isinstance(url, QUrl) else str(url)
        self._url = QUrl(self._wanted)
        if self._core is not None:
            self._core.Navigate(self._wanted)

    def url(self):
        return self._url

    def can(self, back):
        return bool(self._core is not None and (self._core.CanGoBack if back else self._core.CanGoForward))

    def back(self):
        if self.can(True):
            self._core.GoBack()

    def forward(self):
        if self.can(False):
            self._core.GoForward()

    def reload(self):
        if self._core is not None:
            self._core.Reload()

    def stop(self):
        if self._core is not None:
            self._core.Stop()

    def page(self):
        """Pas de page Qt ici : les fonctions propres au navigateur habituel ne s'appliquent pas."""
        return None

    def close_view(self):
        """Arrête la lecture et libère Edge."""
        web, form = self._web, self._form
        self._core = self._web = self._form = None
        for part in (web, form):
            if part is not None:
                try:
                    part.Dispose()
                except Exception:  # noqa: BLE001
                    log.exception("Fermeture d'Edge")

    def forget(self):
        """Oublie les connexions des abonnements."""
        if self._core is not None:
            self._core.CookieManager.DeleteAllCookies()


PROBE = """(async()=>{const r={};const test=async(key,name)=>{try{const a=await navigator.requestMediaKeySystemAccess(key,[{initDataTypes:['cenc'],
videoCapabilities:[{contentType:'video/mp4; codecs="avc1.640028"'}],audioCapabilities:[{contentType:'audio/mp4; codecs="mp4a.40.2"'}]}]);
await a.createMediaKeys();r[name]='ok';}catch(e){r[name]=String(e&&e.name||e);}};
await test('com.widevine.alpha','widevine');await test('com.microsoft.playready.recommendation','playready');
r.host=location.host;window.chrome.webview.postMessage(r);})();"""


def edge_test(report):
    """Vérification (GitHub, vrai Windows) : l'onglet s'ouvre-t-il dans une fenêtre Qt, et sait-il lire du contenu protégé ?"""
    import tempfile

    from PySide6.QtWidgets import QApplication, QVBoxLayout
    app = QApplication(sys.argv)
    outcome = {"ok": False, "disponible": available(), "edge": (_net or {}).get("version") if _net else None}
    window = QWidget()
    window.resize(900, 600)
    layout = QVBoxLayout(window)
    view = EdgeView(tempfile.mkdtemp(prefix="cinevo-edge"))
    view._script = "if(window===window.top)window.addEventListener('load',()=>{" + PROBE + "});"
    layout.addWidget(view)

    def done(**more):
        outcome.update(more)
        if view._form is not None:
            outcome["taille"] = [int(view._form.Width), int(view._form.Height)]
        with open(report, "w", encoding="utf-8") as handle:
            json.dump(outcome, handle, ensure_ascii=False)
        view.close_view()
        app.quit()
    view.failed.connect(lambda error: done(erreur=error))
    view.titleChanged.connect(lambda title: outcome.update(titre=title))
    view.urlChanged.connect(lambda url: outcome.update(adresse=url.toString()))
    view.message.connect(lambda text: done(ok=True, lecture=json.loads(text)))
    view.setUrl(QUrl("https://www.netflix.com/login"))
    window.setGeometry(QRect(40, 40, 900, 600))
    window.show()
    QTimer.singleShot(75_000, lambda: done(erreur="délai dépassé"))
    app.exec()
    return 0 if outcome.get("ok") else 1
