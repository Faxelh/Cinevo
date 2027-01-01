"""Fenêtre principale de Cinevo pour Windows : barre latérale, pages, lecteurs, mises à jour."""

import json
import os
import subprocess
import sys
import tempfile
import urllib.request

from PySide6.QtCore import QProcess, QProcessEnvironment, QSettings, QSize, Qt, QThread, QTimer, Signal
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import (QApplication, QButtonGroup, QHBoxLayout, QLabel, QMainWindow, QMessageBox,
                               QPushButton, QStackedWidget, QVBoxLayout, QWidget)

from . import APP_NAME, i18n, theme
from .engine import Engine, cache_dir, data_dir
from .i18n import L
from .audioplayer import AudioBar, AudioEngine, NowPlaying
from .recognition import SoundLibrary
from .videoplayer import VideoPlayer
from .util import Thumbnails, Toast, glyph_icon

REPO = "Faxelh/Cinevo"


def resource(*parts):
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    return os.path.join(base, *parts)


def app_version():
    """Version AA.MM.N, écrite dans version.json par la construction GitHub."""
    try:
        with open(resource("version.json"), encoding="utf-8") as handle:
            data = json.load(handle)
            return data.get("version", "dev"), int(data.get("build", 0))
    except (OSError, ValueError):
        return "dev", 0


class MainWindow(QMainWindow):
    def __init__(self):
        super().__init__()
        self.version, self.build = app_version()
        self.setWindowTitle("Cinevo Pro")
        self.setMinimumSize(QSize(980, 640))
        icon = resource("cinevo.ico")
        if os.path.exists(icon):
            self.setWindowIcon(QIcon(icon))
        self.engine = Engine()
        self.thumbnails = Thumbnails(os.path.join(cache_dir(), "vignettes"))

        from .pages.browser import BrowserPage
        from .pages.download import DownloadPage
        from .pages.home import HomePage
        from .pages.library import LibraryPage
        from .pages.settings import SettingsPage

        central = QWidget()
        root = QHBoxLayout(central)
        root.setContentsMargins(0, 0, 0, 0)
        root.setSpacing(0)
        self.sidebar = QWidget()
        self.sidebar.setObjectName("sidebar")
        self.sidebar.setFixedWidth(210)
        side = QVBoxLayout(self.sidebar)
        side.setContentsMargins(12, 18, 12, 14)
        brand_row = QHBoxLayout()
        brand_row.setContentsMargins(6, 0, 0, 12)
        logo = self.logo = QLabel()
        logo_path = resource("cinevo.png")
        if os.path.exists(logo_path):
            from PySide6.QtGui import QPixmap
            logo.setPixmap(QPixmap(logo_path).scaled(34, 34, Qt.AspectRatioMode.KeepAspectRatio,
                                                     Qt.TransformationMode.SmoothTransformation))
        # Le nom est déjà dans la barre de titre de Windows : ici, seulement l'icône choisie.
        logo.setToolTip(APP_NAME)
        brand_row.addWidget(logo)
        brand_row.addStretch(1)
        side.addLayout(brand_row)

        right = QWidget()
        right_layout = QVBoxLayout(right)
        right_layout.setContentsMargins(0, 0, 0, 0)
        right_layout.setSpacing(0)
        self.stack = QStackedWidget()
        right_layout.addWidget(self.stack, 1)
        self.audio_engine = AudioEngine(os.path.join(cache_dir(), "pochettes"))
        self.audio = AudioBar(self, self.audio_engine)
        right_layout.addWidget(self.audio)

        # « Mon espace » : ce que jouent les deux lecteurs entre dans le journal.
        from .journal import Space
        self.space = Space(os.path.join(data_dir(), "mon-espace"))
        from .account import Account
        self.account = Account(self.engine, self.space)
        self.engine.ready.connect(lambda _info: self.account.restore())
        self.engine.ready.connect(lambda _info: QTimer.singleShot(20_000, self.account.keep_tops_fresh))
        self.audio_engine.position_changed.connect(self._heard)
        self.home = HomePage(self)
        # Bibliothèque de reconnaissance : remplie peu à peu, une fois l'app tranquille.
        self.sounds = SoundLibrary(self.engine, os.path.join(data_dir(), "reconnaissance"))
        self._sounds_timer = QTimer(self)
        self._sounds_timer.setSingleShot(True)
        self._sounds_timer.setInterval(25000)
        self._sounds_timer.timeout.connect(lambda: self.sounds.refresh((self.engine.library or {}).get("entries")))
        self.engine.library_changed.connect(lambda _l: self._sounds_timer.start())
        self.download = DownloadPage(self)
        self.library = LibraryPage(self)
        self.browser = BrowserPage(self)
        from .pages.tools import ToolsPage
        self.tools = ToolsPage(self)
        from .pages.devices import DevicesPage
        self.devices = DevicesPage(self)
        from .pages.films import FilmsPage
        self.films = FilmsPage(self)
        from .pages.chooser import PlannedPage
        self.planned = PlannedPage(self)
        from .pages.space import SpacePage
        self.space_page = SpacePage(self)
        self.settings_page = SettingsPage(self)
        self.now_playing = NowPlaying(self, self.audio_engine)
        self.video = VideoPlayer()
        self.video.closed.connect(self._close_video)
        from .link import DeviceLink
        self.link = DeviceLink(self.engine)
        self.video.watched.connect(self.link.mark)
        self.video.elsewhere = self.link.newer
        self.video.engine = self.engine
        self.devices.add_link(self.link)
        self.video.last_seen = lambda path: next((e["start"] + e["seconds"] for e in self.space.journal.events if e["path"] == path), None)
        self.video.player.positionChanged.connect(self._watched)
        self.video.closed.connect(lambda: self.home.refresh())
        self.video.closed.connect(lambda: self.library.view.viewport().update())
        self.pages = [("home", L("Accueil"), self.home), ("download", L("Télécharger"), self.download),
                      ("library", L("Bibliothèque"), self.library), ("globe", L("Navigateur"), self.browser),
                      ("\uE787", L("Programmé"), self.planned),
                      ("\uE8B2", L("Films libres"), self.films),
                      ("\uE90F", L("Outils"), self.tools),
                      ("\uE8EA", L("Mes appareils"), self.devices),
                      ("\uE77B", L("Mon espace"), self.space_page), ("settings", L("Réglages"), self.settings_page)]
        self.group = QButtonGroup(self)
        self.nav = []
        for index, (glyph, label, page) in enumerate(self.pages):
            self.stack.addWidget(page)
            button = QPushButton("  " + label)
            button.setIcon(glyph_icon(glyph))
            button.setIconSize(QSize(18, 18))
            button.setProperty("glyph", glyph)
            button.setObjectName("navButton")
            button.setCheckable(True)
            button.setCursor(Qt.CursorShape.PointingHandCursor)
            button.clicked.connect(lambda _c=False, i=index: self.show_page(i))
            self.group.addButton(button)
            side.addWidget(button)
            self.nav.append(button)
        self.stack.addWidget(self.video)
        self.stack.addWidget(self.now_playing)
        side.addStretch(1)
        self.status = QLabel(L("Démarrage du moteur…"))
        self.status.setObjectName("subtitle")
        self.status.setWordWrap(True)
        self._pending_update = None
        self.update_pill = QPushButton()
        self.update_pill.setObjectName("updatePill")
        self.update_pill.setIcon(glyph_icon("download", "#FFFFFF"))
        self.update_pill.setCursor(Qt.CursorShape.PointingHandCursor)
        self.update_pill.clicked.connect(lambda: self.open_update())
        self.update_pill.hide()
        side.addWidget(self.update_pill)
        side.addWidget(self.status)
        root.addWidget(self.sidebar)
        root.addWidget(right, 1)
        self.setCentralWidget(central)
        self.toaster = Toast(central)
        self._previous_page = 0
        self.show_page(0)

        self.engine.ready.connect(self._ready)
        # Séries suivies et téléchargements programmés : un coup d'œil par minute, sans rien lire sur Internet si rien n'est dû.
        self._planner = QTimer(self)
        self._planner.setInterval(60_000)
        self._planner.timeout.connect(self._plan)
        self.engine.ready.connect(lambda _info: [self._planner.start(), QTimer.singleShot(15_000, self._plan)])
        self.engine.failed.connect(lambda error: self.status.setText(L("Moteur indisponible : {error}", error=error)))
        self.engine.finished_item.connect(lambda e: self.toast(L("Téléchargé : {title}", title=e.get("title") or "")))
        self.engine.failed_item.connect(lambda e: self.toast(L("Échec : {title}", title=e.get("title") or "")))
        self.engine.network.connect(lambda online: self.toast(L("Connexion rétablie.") if online else L("Connexion perdue : les téléchargements reprendront tout seuls.")))
        self.engine.jobs_changed.connect(self._jobs)
        self.engine.start()
        self.restoreGeometry(QSettings().value("geometry", b""))
        self.kids = None                     # fenêtre de l'Espace enfant, quand il est ouvert
        QTimer.singleShot(1500, lambda: self.kids or self._whats_new())
        from . import appicon, season
        QTimer.singleShot(2600, lambda: self.kids or season.offer(self))
        QTimer.singleShot(800, lambda: appicon.startup(self, self.build))
        if QSettings().value("autoUpdate", True, type=bool):
            QTimer.singleShot(4000, lambda: self.kids or self.check_updates(manual=False))

    def open_kids(self, state):
        """L'Espace enfant prend tout l'écran, à la place de cette fenêtre."""
        from .kids import KidsWindow
        if not state.active:
            state.start()
        self.audio_engine.pause()
        self.video.close_player()
        self.kids = KidsWindow(state, self.thumbnails)
        self.kids.left.connect(self._kids_left)
        QApplication.setQuitOnLastWindowClosed(False)
        self.kids.open()
        self.hide()

    def _kids_left(self):
        self.show()
        QApplication.setQuitOnLastWindowClosed(True)
        self.kids = None

    def _plan(self):
        def done(result):
            for item in result.get("started") or []:
                self.toast(L("{title} : {n} nouveau(x)", title=item["title"][:60], n=item["count"]))
            if result.get("started") and self.planned.isVisible():
                self.planned.show_items(result.get("items") or [])
        self.engine.call_async("follow", done, do="tick")

    # -- journal de lecture -----------------------------------------------

    def _heard(self, _ms, _duration):
        path = self.audio_engine.current()
        if path and self.audio_engine.playing():
            self.space.played(path, os.path.splitext(os.path.basename(path))[0], video=False)

    def _watched(self, _ms):
        path = self.video.current()
        if path and self.video.player.isPlaying():
            self.space.played(path, self.video.titles.get(path) or os.path.splitext(os.path.basename(path))[0], video=True)

    # -- navigation -------------------------------------------------------

    def show_page(self, index):
        self.stack.setCurrentIndex(index)
        self.nav[index].setChecked(True)
        self._previous_page = index

    def set_sidebar_visible(self, visible):
        self.sidebar.setVisible(visible)
        self.audio.setVisible(visible and bool(self.audio_engine.queue))

    def browser_full_screen(self, on):
        """Vidéo en plein écran depuis une page du navigateur."""
        if on == self.isFullScreen():
            return
        if on:
            self._was_maximized = self.isMaximized()
        self.set_sidebar_visible(not on)
        if on:
            self.showFullScreen()
        elif getattr(self, "_was_maximized", False):
            self.showMaximized()
        else:
            self.showNormal()

    def open_site(self, url):
        if self.browser.tab.blank:
            self.browser.load(url)
        else:
            self.browser.new_tab(url)
        self.show_page(next(i for i, page in enumerate(self.pages) if page[2] is self.browser))

    def open_page(self, name):
        page = getattr(self, name)
        self.show_page(next(i for i, entry in enumerate(self.pages) if entry[2] is page))

    def open_download(self, url, start=False):
        self.show_page(1)
        self.download.set_link(url)
        if start:
            self.download.start_download()
        else:
            self.download.analyze()

    def play_videos(self, files, index=0):
        self.audio_engine.pause()
        choice = QSettings().value("videoPlayer", "cinevo")
        if choice != "cinevo" and files and not self.video.pending_start:
            from . import otherplayer
            index = max(0, min(index, len(files) - 1))
            if otherplayer.open_with(choice, files, index, int(QSettings().value("pos/" + files[index], 0)) / 1000, self.engine.library):
                return
        self.stack.setCurrentWidget(self.video)
        self.video.open_files(files, index)

    def play_stream(self, streams, index=0):
        """Films libres : [(adresse, titre)] lus directement en ligne."""
        self.audio_engine.pause()
        self.stack.setCurrentWidget(self.video)
        self.video.open_streams(streams, index)

    def play_audio(self, files, index=0):
        if self.video.player.source().isValid():
            self.video.player.pause()
        self.audio_engine.play(files, index)

    def open_now_playing(self):
        if self.audio_engine.queue:
            self.stack.setCurrentWidget(self.now_playing)

    def close_now_playing(self):
        self.show_page(self._previous_page)

    def open_tool(self, path, key="compress"):
        self.show_page(self.pages.index(next(p for p in self.pages if p[2] is self.tools)))
        self.tools.open_with(path, key)

    def play_path(self, path):
        if not path:
            return
        from .util import is_audio
        if is_audio({"filepath": path}):
            self.play_audio([path])
        else:
            self.play_videos([path])

    def _close_video(self):
        self.show_page(self._previous_page)

    def bring_forward(self):
        if self.kids is not None:            # relancer Cinevo ne sort pas de l'Espace enfant
            self.kids.open()
            return
        self.setWindowState(self.windowState() & ~Qt.WindowState.WindowMinimized)
        self.show()
        self.raise_()
        self.activateWindow()

    def toast(self, text):
        self.toaster.show_text(text)

    def apply_theme(self):
        theme.apply(QApplication.instance())
        self.library.view.viewport().update()
        for button in self.nav:
            button.setIcon(glyph_icon(button.property("glyph")))

    # -- moteur -----------------------------------------------------------

    def _ready(self, info):
        self.status.setText(L("Moteur prêt · yt-dlp {version}", version=info.get("ytdlp") or "?"))

    def _jobs(self, jobs):
        active = sum(1 for j in jobs if j.get("active"))
        text = "  " + L("Télécharger") + (f"  ({active})" if active else "")
        self.nav[1].setText(text)

    # -- mises à jour -----------------------------------------------------

    def check_updates(self, manual=False):
        from . import updates
        self._update = updates.UpdateCheck(self)
        self._update.found.connect(lambda result: self._update_found(result, manual))
        self._update.start()

    def _update_found(self, result, manual):
        from . import updates
        if not result or result.get("error") or result.get("build", 0) <= self.build:
            self.show_update_pill(None)
            if manual:
                QMessageBox.information(self, L("Mises à jour"),
                                        L("Vérification impossible. Vérifiez la connexion.") if result.get("error")
                                        else L("Cinevo est à jour."))
            return
        self.settings_page.set_update(result)
        if manual or not (updates.snoozed() or updates.ignored(result["build"])):
            self.open_update(result)
        elif not updates.ignored(result["build"]):
            self.show_update_pill(result)

    def open_update(self, info=None):
        from .updates import UpdateDialog
        info = info or self._pending_update
        if info:
            UpdateDialog(self, info).exec()

    def show_update_pill(self, info):
        """Pastille discrète dans la barre latérale quand une mise à jour attend."""
        self._pending_update = info
        if info:
            self.update_pill.setText("  " + L("Mise à jour {version}", version=info.get("version")))
            self.update_pill.setToolTip(L("Une nouvelle version de Cinevo est prête : cliquez pour voir ce qui change."))
        self.update_pill.setVisible(bool(info))

    def install_update(self, path):
        subprocess.Popen([path, "/SILENT", "/CLOSEAPPLICATIONS"], close_fds=True)
        QApplication.instance().quit()

    def _whats_new(self):
        from . import updates
        previous = updates.just_updated(self.build)
        if previous is None:
            return
        changes = updates.since(updates.bundled_changes(), previous) or updates.bundled_changes()[:1]
        if changes:
            updates.WhatsNewDialog(self, changes).exec()

    # -- fermeture --------------------------------------------------------

    def offer_restart(self, title, text):
        """Certains réglages demandent un redémarrage : Cinevo s'en charge."""
        box = QMessageBox(QMessageBox.Icon.Information, title, text, parent=self)
        now = box.addButton(L("Redémarrer maintenant"), QMessageBox.ButtonRole.AcceptRole)
        box.addButton(L("Plus tard"), QMessageBox.ButtonRole.RejectRole)
        box.exec()
        if box.clickedButton() is now:
            self.restart = True
            if not self.close():
                self.restart = False

    def closeEvent(self, event):
        if self.tools.busy() and QMessageBox.question(
                self, L("Outils"), L("Une copie est en cours de création. Fermer Cinevo et l'abandonner ?")) != QMessageBox.StandardButton.Yes:
            event.ignore()
            return
        QSettings().setValue("geometry", self.saveGeometry())
        self.sounds.stop()
        self.space.save()
        self.download.recognize.stop()
        self.tools.release()
        self.video.close_player()
        self.devices.release()
        self.browser.release()
        self.engine.shutdown()
        super().closeEvent(event)


def self_test(report):
    """Vérification de l'app construite (GitHub) : le moteur et yt-dlp démarrent-ils ? Écrit le résultat dans « report »."""
    from PySide6.QtCore import QCoreApplication
    app = QCoreApplication(sys.argv)
    engine = Engine()
    outcome = {"ok": False}

    def finish(result):
        outcome.update(result if isinstance(result, dict) else {"error": str(result)})
        outcome["ok"] = not outcome.get("error")
        with open(report, "w", encoding="utf-8") as handle:
            json.dump(outcome, handle, ensure_ascii=False)
        engine.shutdown()
        app.quit()

    def rehearse(result):
        """Le moteur reçu passe-t-il devant celui de l'app construite ? (« réseau » ne dit rien de l'app)"""
        def done(answer):
            state = str(answer.get("result") or answer.get("error"))
            finish(dict(result, moteur=state, **({} if state == "ok" or state.startswith("réseau") else {"error": state})))
        engine.call_async("engine_rehearse", done)
    engine.ready.connect(rehearse)
    engine.failed.connect(lambda error: finish({"error": error}))
    QTimer.singleShot(90_000, lambda: finish({"error": "délai dépassé"}))
    engine.start()
    app.exec()
    return 0 if outcome.get("ok") else 1


def start_notice(window, details):
    box = QMessageBox(QMessageBox.Icon.Information, L("Cinevo a repris en douceur"),
                      L("Cinevo s'était fermé deux fois de suite à l'ouverture. Cette fois, il s'ouvre sans l'accélération graphique du navigateur. Vos fichiers et vos réglages sont intacts."),
                      QMessageBox.StandardButton.Ok, window)
    if details:
        copy = box.addButton(L("Copier le rapport"), QMessageBox.ButtonRole.ActionRole)
        copy.clicked.connect(lambda: QApplication.clipboard().setText(details))
    box.open()


def own_name_only():
    """« Faxel » était le nom de départ pour tout le monde : chacun retrouve le sien, ou aucun."""
    settings = QSettings()
    if not settings.value("ownNameOnly", False, type=bool):
        settings.setValue("ownNameOnly", True)
        if settings.value("profile/name", "") == "Faxel":
            settings.remove("profile/name")


def main():
    QApplication.setOrganizationName("Faxel")
    QApplication.setApplicationName(APP_NAME)
    own_name_only()
    if "--self-test" in sys.argv:
        index = sys.argv.index("--self-test")
        return self_test(sys.argv[index + 1] if len(sys.argv) > index + 1 else "self-test.json")
    if "--edge-test" in sys.argv:
        from .edge import edge_test
        return edge_test(sys.argv[sys.argv.index("--edge-test") + 1])
    if sys.platform.startswith("win"):
        # Barre des tâches : l'icône de Cinevo (et non celle de Python), fenêtres regroupées.
        try:
            import ctypes
            ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("Faxel.Cinevo")
        except Exception:  # noqa: BLE001
            pass
    if not QSettings().value("browserGpu", True, type=bool):
        # Réglages › Navigateur : à désactiver si l'image scintille avec une carte graphique particulière.
        flags = os.environ.get("QTWEBENGINE_CHROMIUM_FLAGS", "")
        os.environ["QTWEBENGINE_CHROMIUM_FLAGS"] = (flags + " --disable-gpu --disable-gpu-compositing").strip()
    from . import guard
    start = guard.StartGuard()
    app = QApplication(sys.argv)
    guard.install_logs()
    lock = guard.SingleInstance()
    if not lock.first:
        return 0          # Cinevo est déjà ouvert : sa fenêtre vient d'être ramenée devant
    start.begin()
    QTimer.singleShot(20_000, start.calm)
    if os.path.exists(resource("cinevo.ico")):
        app.setWindowIcon(QIcon(resource("cinevo.ico")))
    i18n.init()
    theme.apply(app)
    window = MainWindow()
    from .kids import KidsState
    kids = KidsState()
    if kids.active:
        window.open_kids(kids)
    else:
        window.show()
        if start.safe:
            QTimer.singleShot(1200, lambda: start_notice(window, start.details()))
    lock.activated.connect(window.bring_forward)
    code = app.exec()
    start.calm()
    if getattr(window, "restart", False):
        lock.release()
        # Une application construite avec PyInstaller doit repartir de zéro, pas comme un enfant de celle-ci.
        environment = QProcessEnvironment.systemEnvironment()
        environment.insert("PYINSTALLER_RESET_ENVIRONMENT", "1")
        process = QProcess()
        process.setProcessEnvironment(environment)
        process.setProgram(sys.executable)
        process.setArguments([] if getattr(sys, "frozen", False) else sys.orig_argv[1:])
        process.startDetached()
    return code
