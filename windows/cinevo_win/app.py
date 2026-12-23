"""Fenêtre principale de Cinevo pour Windows : barre latérale, pages, lecteurs, mises à jour."""

import json
import os
import subprocess
import sys
import tempfile
import urllib.request

from PySide6.QtCore import QSettings, QSize, Qt, QThread, QTimer, Signal
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import (QApplication, QButtonGroup, QHBoxLayout, QLabel, QMainWindow, QMessageBox,
                               QPushButton, QStackedWidget, QVBoxLayout, QWidget)

from . import APP_NAME, i18n, theme
from .engine import Engine, cache_dir
from .i18n import L
from .audioplayer import AudioBar, AudioEngine, NowPlaying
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


class UpdateCheck(QThread):
    found = Signal(dict)

    def run(self):
        try:
            request = urllib.request.Request(f"https://api.github.com/repos/{REPO}/releases?per_page=30",
                                             headers={"Accept": "application/vnd.github+json", "User-Agent": "Cinevo"})
            with urllib.request.urlopen(request, timeout=12) as response:
                releases = json.loads(response.read().decode("utf-8"))
        except Exception:  # noqa: BLE001
            self.found.emit({})
            return
        for release in releases:
            tag = release.get("tag_name") or ""
            if not tag.startswith("windows-") or release.get("draft"):
                continue
            asset = next((a for a in release.get("assets") or [] if a.get("name", "").lower().endswith(".exe")), None)
            if asset:
                try:
                    build = int(tag.split("-", 1)[1])
                except ValueError:
                    continue
                self.found.emit({"build": build, "url": asset.get("browser_download_url"),
                                 "name": release.get("name") or tag})
                return
        self.found.emit({})


class MainWindow(QMainWindow):
    def __init__(self):
        super().__init__()
        self.version, self.build = app_version()
        self.setWindowTitle(APP_NAME)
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
        logo = QLabel()
        logo_path = resource("cinevo.png")
        if os.path.exists(logo_path):
            from PySide6.QtGui import QPixmap
            logo.setPixmap(QPixmap(logo_path).scaled(34, 34, Qt.AspectRatioMode.KeepAspectRatio,
                                                     Qt.TransformationMode.SmoothTransformation))
        brand = QLabel(APP_NAME)
        brand.setStyleSheet(f"font-size:22px; font-weight:800; color:{theme.accent()}; padding:0 4px;")
        self.brand = brand
        brand_row.addWidget(logo)
        brand_row.addWidget(brand, 1)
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

        self.home = HomePage(self)
        self.download = DownloadPage(self)
        self.library = LibraryPage(self)
        self.browser = BrowserPage(self)
        from .pages.tools import ToolsPage
        self.tools = ToolsPage(self)
        self.settings_page = SettingsPage(self)
        self.now_playing = NowPlaying(self, self.audio_engine)
        self.video = VideoPlayer()
        self.video.closed.connect(self._close_video)
        self.video.closed.connect(lambda: self.home._fill_resume())
        self.video.closed.connect(lambda: self.library.view.viewport().update())
        self.pages = [("home", L("Accueil"), self.home), ("download", L("Télécharger"), self.download),
                      ("library", L("Bibliothèque"), self.library), ("globe", L("Navigateur"), self.browser),
                      ("\uE90F", L("Outils"), self.tools), ("settings", L("Réglages"), self.settings_page)]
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
        side.addWidget(self.status)
        root.addWidget(self.sidebar)
        root.addWidget(right, 1)
        self.setCentralWidget(central)
        self.toaster = Toast(central)
        self._previous_page = 0
        self.show_page(0)

        self.engine.ready.connect(self._ready)
        self.engine.failed.connect(lambda error: self.status.setText(L("Moteur indisponible : {error}", error=error)))
        self.engine.finished_item.connect(lambda e: self.toast(L("Téléchargé : {title}", title=e.get("title") or "")))
        self.engine.failed_item.connect(lambda e: self.toast(L("Échec : {title}", title=e.get("title") or "")))
        self.engine.network.connect(lambda online: self.toast(L("Connexion rétablie.") if online else L("Connexion perdue : les téléchargements reprendront tout seuls.")))
        self.engine.jobs_changed.connect(self._jobs)
        self.engine.start()
        self.restoreGeometry(QSettings().value("geometry", b""))
        if QSettings().value("autoUpdate", True, type=bool):
            QTimer.singleShot(4000, lambda: self.check_updates(manual=False))

    # -- navigation -------------------------------------------------------

    def show_page(self, index):
        self.stack.setCurrentIndex(index)
        self.nav[index].setChecked(True)
        self._previous_page = index

    def set_sidebar_visible(self, visible):
        self.sidebar.setVisible(visible)
        self.audio.setVisible(visible and bool(self.audio_engine.queue))

    def open_download(self, url, start=False):
        self.show_page(1)
        self.download.set_link(url)
        if start:
            self.download.start_download()
        else:
            self.download.analyze()

    def play_videos(self, files, index=0):
        self.audio_engine.pause()
        self.stack.setCurrentWidget(self.video)
        self.video.open_files(files, index)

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

    def toast(self, text):
        self.toaster.show_text(text)

    def apply_theme(self):
        theme.apply(QApplication.instance())
        self.brand.setStyleSheet(f"font-size:22px; font-weight:800; color:{theme.accent()}; padding:0 4px;")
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
        self._update = UpdateCheck(self)
        self._update.found.connect(lambda result: self._update_found(result, manual))
        self._update.start()

    def _update_found(self, result, manual):
        if not result or result.get("build", 0) <= self.build:
            if manual:
                QMessageBox.information(self, L("Mises à jour"), L("Cinevo est à jour."))
            return
        answer = QMessageBox.question(self, L("Mise à jour disponible"),
                                      L("Une nouvelle version de Cinevo est disponible ({name}). L'installer maintenant ?",
                                        name=result.get("name")))
        if answer != QMessageBox.StandardButton.Yes:
            return
        self.toast(L("Téléchargement de la mise à jour…"))
        target = os.path.join(tempfile.gettempdir(), "Cinevo-Setup.exe")

        def fetch():
            try:
                urllib.request.urlretrieve(result["url"], target)
                return True
            except Exception:  # noqa: BLE001
                return False

        class Fetch(QThread):
            done = Signal(bool)

            def run(inner):
                inner.done.emit(fetch())
        self._fetch = Fetch(self)
        self._fetch.done.connect(lambda ok: self._install(target) if ok else self.toast(L("Téléchargement impossible.")))
        self._fetch.start()

    def _install(self, path):
        subprocess.Popen([path, "/SILENT", "/CLOSEAPPLICATIONS"], close_fds=True)
        QApplication.instance().quit()

    # -- fermeture --------------------------------------------------------

    def closeEvent(self, event):
        QSettings().setValue("geometry", self.saveGeometry())
        self.video.close_player()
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
    engine.ready.connect(finish)
    engine.failed.connect(lambda error: finish({"error": error}))
    QTimer.singleShot(90_000, lambda: finish({"error": "délai dépassé"}))
    engine.start()
    app.exec()
    return 0 if outcome.get("ok") else 1


def main():
    QApplication.setOrganizationName("Faxel")
    QApplication.setApplicationName(APP_NAME)
    if "--self-test" in sys.argv:
        index = sys.argv.index("--self-test")
        return self_test(sys.argv[index + 1] if len(sys.argv) > index + 1 else "self-test.json")
    if sys.platform.startswith("win"):
        # Barre des tâches : l'icône de Cinevo (et non celle de Python), fenêtres regroupées.
        try:
            import ctypes
            ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("Faxel.Cinevo")
        except Exception:  # noqa: BLE001
            pass
    app = QApplication(sys.argv)
    if os.path.exists(resource("cinevo.ico")):
        app.setWindowIcon(QIcon(resource("cinevo.ico")))
    i18n.init()
    theme.apply(app)
    window = MainWindow()
    window.show()
    return app.exec()
