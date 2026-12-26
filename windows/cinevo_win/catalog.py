"""« Nos applications » : toutes les apps de Faxel, avec de quoi les obtenir depuis le PC."""

import json
import os
import threading
import urllib.request

from PySide6.QtCore import QObject, Qt, QUrl, Signal
from PySide6.QtGui import QDesktopServices, QPixmap
from PySide6.QtWidgets import QApplication, QFrame, QHBoxLayout, QLabel, QPushButton, QVBoxLayout, QWidget

from .i18n import L

# (nom, dépôt, icône, description, plateformes) par ordre alphabétique
APPS = (
    ("Cinevo", "Faxelh/Cinevo", "cinevo",
     "Vos vidéos et séries hors ligne : téléchargement, sous-titres IA, doublage et plus.", ("iPhone", "Android", "Windows")),
    ("Fremote", "Faxelh/fremote", "fremote",
     "Télécommande Google TV et Android TV : croix, clavier, pavé tactile, lanceur d'apps. Rien à installer sur la télé.",
     ("iPhone", "Android", "Windows")),
    ("Music", "Faxelh/Music", "music",
     "Votre musique hors ligne : paroles synchronisées, égaliseur, karaoké, sonneries et plus.", ("iPhone", "Android")),
    ("Nyx Downloader", "Faxelh/Nyx-Downloader-3.0.0", None,
     "Téléchargeur de vidéos et de sons pour PC, avec convertisseur MP3 et MP4.", ("Windows",)),
)
ME = "Faxelh/Cinevo"
# Là où l'installateur de chaque app la pose sur ce PC.
INSTALLED = {"Faxelh/fremote": r"Programs\Fremote\fremote.exe"}


def installed(repo):
    """Chemin de l'app si elle est déjà sur ce PC, sinon None."""
    base, relative = os.environ.get("LOCALAPPDATA"), INSTALLED.get(repo)
    path = os.path.join(base, relative) if base and relative else None
    return path if path and os.path.isfile(path) else None


def latest(repo, suffix):
    """(version, adresse) du dernier fichier publié avec cette extension, sinon None."""
    request = urllib.request.Request(f"https://api.github.com/repos/{repo}/releases?per_page=40",
                                     headers={"Accept": "application/vnd.github+json", "User-Agent": "Cinevo-Windows"})
    with urllib.request.urlopen(request, timeout=12) as reply:
        for release in json.load(reply):
            if release.get("draft"):
                continue
            for asset in release.get("assets") or []:
                if (asset.get("name") or "").lower().endswith(suffix) and asset.get("browser_download_url"):
                    return (release.get("name") or "").strip().rsplit(" ", 1)[-1], asset["browser_download_url"]
    return None


class _Finder(QObject):
    found = Signal(str, object)

    def __init__(self, parent):
        super().__init__(parent)
        self.started = False

    def start(self):
        """Une seule fois par lancement, quand la page est ouverte."""
        if self.started:
            return
        self.started = True
        threading.Thread(target=self._run, daemon=True).start()

    def _run(self):
        for _name, repo, _icon, _pitch, platforms in APPS:
            if repo == ME:
                continue
            try:
                result = latest(repo, ".exe" if "Windows" in platforms else ".apk")
            except Exception:
                continue  # hors ligne ou limite de GitHub : les boutons vers GitHub restent
            try:
                self.found.emit(repo, result)
            except RuntimeError:
                return  # fenêtre fermée entre-temps


class _AppCard(QFrame):
    def __init__(self, name, repo, icon, pitch, platforms, version):
        super().__init__()
        self.setObjectName("card")
        self.repo, self.platforms, self.link = repo, platforms, None
        row = QHBoxLayout(self)
        row.setContentsMargins(18, 16, 18, 16)
        row.setSpacing(16)
        picture = QLabel()
        picture.setFixedSize(64, 64)
        if icon:
            path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "apps", icon + ".png")
            from .util import rounded
            pixmap = QPixmap(path)
            if not pixmap.isNull():
                picture.setPixmap(rounded(pixmap, 64, 64, 15))
        else:
            picture.setText("N")
            picture.setAlignment(Qt.AlignmentFlag.AlignCenter)
            picture.setStyleSheet("background:qlineargradient(x1:0,y1:0,x2:1,y2:1,stop:0 #5856D6,stop:1 #111116);"
                                  " color:white; border-radius:15px; font-size:28px; font-weight:800;")
        row.addWidget(picture, 0, Qt.AlignmentFlag.AlignTop)
        texts = QVBoxLayout()
        texts.setSpacing(4)
        title = QLabel(name)
        title.setStyleSheet("font-size:18px; font-weight:700;")
        texts.addWidget(title)
        about = QLabel(L(pitch))
        about.setWordWrap(True)
        texts.addWidget(about)
        self.facts = QLabel()
        self.facts.setObjectName("subtitle")
        texts.addWidget(self.facts)
        buttons = QHBoxLayout()
        buttons.setSpacing(8)
        self.get = QPushButton()
        self.get.clicked.connect(lambda: self.link and QDesktopServices.openUrl(QUrl(self.link)))
        self.get.hide()
        page = QPushButton(L("Ouvrir la page GitHub"))
        page.clicked.connect(lambda: QDesktopServices.openUrl(QUrl("https://github.com/" + repo + ("" if repo == ME or "iPhone" not in platforms else "/releases"))))
        buttons.addWidget(self.get)
        path = installed(repo)
        if path:
            launch = QPushButton(L("Ouvrir"))
            launch.clicked.connect(lambda: QDesktopServices.openUrl(QUrl.fromLocalFile(path)))
            buttons.insertWidget(0, launch)
        buttons.addWidget(page)
        if "iPhone" in platforms:
            copy = QPushButton(L("Copier l'adresse de la source"))
            copy.setToolTip("SideStore (iPhone)")
            copy.clicked.connect(lambda: (QApplication.clipboard().setText(
                f"https://github.com/{repo}/releases/download/ios-source/source.json"), copy.setText(L("Adresse copiée"))))
            buttons.addWidget(copy)
        buttons.addStretch(1)
        texts.addLayout(buttons)
        row.addLayout(texts, 1)
        self._facts(version, L("Cette application") if repo == ME else None)

    def _facts(self, version, state=None):
        parts = [" · ".join(self.platforms), state, L("Version {version}", version=version) if version else None]
        self.facts.setText("     ".join(p for p in parts if p))

    def show_release(self, result):
        if result:
            version, self.link = result
            self._facts(version)
            self.get.setText(L("Télécharger pour Windows") if "Windows" in self.platforms else L("Télécharger l'APK (Android)"))
            self.get.show()
        elif "iPhone" not in self.platforms:
            self.facts.setText(" · ".join(self.platforms) + "     " + L("L'installateur Windows n'est pas encore publié."))


class AppsPanel(QWidget):
    def __init__(self, version):
        super().__init__()
        box = QVBoxLayout(self)
        box.setContentsMargins(0, 6, 0, 0)
        box.setSpacing(12)
        self.cards = {}
        for name, repo, icon, pitch, platforms in APPS:
            card = _AppCard(name, repo, icon, pitch, platforms, version if repo == ME else None)
            self.cards[repo] = card
            box.addWidget(card)
        self.finder = _Finder(self)
        self.finder.found.connect(lambda repo, result: self.cards[repo].show_release(result))

    def showEvent(self, event):
        super().showEvent(event)
        self.finder.start()
