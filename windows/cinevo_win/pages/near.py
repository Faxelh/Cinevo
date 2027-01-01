"""D'un appareil à l'autre, en Wi-Fi local : envoyer ou recevoir des photos, des vidéos et de la musique, avec un code à usage
unique. Le moteur (transfer.py) fait tout ; cette fenêtre le montre."""

import os
import platform

from PySide6.QtCore import Qt, QTimer
from PySide6.QtGui import QColor, QFont, QImage, QPixmap
from PySide6.QtWidgets import QDialog, QFileDialog, QHBoxLayout, QLabel, QLineEdit, QListWidget, QProgressBar, QPushButton, QVBoxLayout

from ..i18n import L
from ..util import clock, size
from .library import reveal

KINDS = "*.jpg *.jpeg *.png *.webp *.gif *.heic *.heif *.mp4 *.mov *.m4v *.3gp *.mp3 *.m4a *.aac *.wav *.flac *.apk *.apks"


def rows_pixmap(rows, side=260):
    """Le QR code du moteur : une chaîne de 0 et de 1 par ligne, avec quatre cases blanches autour."""
    count = len(rows) + 8
    image = QImage(count, count, QImage.Format.Format_RGB32)
    image.fill(QColor("white"))
    for y, row in enumerate(rows):
        for x, sign in enumerate(row):
            if sign == "1":
                image.setPixelColor(x + 4, y + 4, QColor("black"))
    scale = max(1, side // count)
    return QPixmap.fromImage(image.scaled(count * scale, count * scale))


class NearDialog(QDialog):
    def __init__(self, window, paths=None):
        super().__init__(window)
        self.window_, self.paths, self.state, self.asking = window, paths, {}, False
        self.setWindowTitle(L("De téléphone à téléphone"))
        self.resize(480, 620)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(24, 22, 24, 22)
        layout.setSpacing(12)
        self.code = QLabel()
        self.code.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.title = QLabel()
        self.title.setObjectName("section")
        self.title.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.title.setWordWrap(True)
        self.title.setTextFormat(Qt.TextFormat.PlainText)
        self.detail = QLabel()
        self.detail.setObjectName("subtitle")
        self.detail.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.detail.setWordWrap(True)
        self.typed = QLineEdit()
        self.typed.setPlaceholderText("XXXX-XXXX-XXXX-XXXX")
        self.typed.setMinimumHeight(44)
        self.typed.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.typed.setFont(QFont("Consolas", 14))
        self.typed.returnPressed.connect(self._receive)
        self.progress = QProgressBar()
        self.progress.setRange(0, 1000)
        self.list = QListWidget()
        for widget in (self.code, self.title, self.detail, self.typed, self.progress):
            layout.addWidget(widget)
        layout.addWidget(self.list, 1)
        buttons = QHBoxLayout()
        self.no, self.yes, self.folder, self.leave = QPushButton(L("Refuser")), QPushButton(), QPushButton(L("Ouvrir le dossier")), QPushButton()
        self.yes.setObjectName("primary")
        self.no.clicked.connect(lambda: self._send("reply", accept=False))
        self.yes.clicked.connect(self._yes)
        self.folder.clicked.connect(lambda: reveal((self.state.get("photos") or self.state.get("apps") or [""])[0]))
        self.leave.clicked.connect(self.reject)
        for button in (self.no, self.folder, self.yes, self.leave):
            button.setMinimumHeight(40)
            buttons.addWidget(button)
        layout.addLayout(buttons)
        self.timer = QTimer(self)
        self.timer.timeout.connect(self._tick)
        self._show({"phase": "idle"})
        if paths:
            self._offer()
        self.timer.start(500)

    def _offer(self):
        self._send("offer", picked=self.paths)

    def _send(self, action, **values):
        self.asking = True
        self.window_.engine.call_async("transfer", self._show, do=action, device=platform.node() or "PC", **values)

    def _tick(self):
        if not self.asking:
            self._send("status")

    def _receive(self):
        if len("".join(c for c in self.typed.text() if c.isalnum())) == 16:
            self._send("receive", code=self.typed.text(), apps=True)

    def _yes(self):
        phase = self.state.get("phase")
        if phase == "asking":
            self._send("reply", accept=True)
        elif self.paths:
            self._offer()
        else:
            self._receive()

    def _show(self, state):
        self.asking = False
        if "phase" not in state:
            return
        self.state, phase, peer = state, state["phase"], state.get("peer") or ""
        files, total, done = state.get("files") or [], state.get("total") or 0, state.get("done") or 0
        moving, resting = phase in ("sending", "receiving"), phase in ("idle", "failed", "refused")
        names = [f'{f["title"]}   ·   {size(f["size"])}' for f in files]
        if names != [self.list.item(k).text() for k in range(self.list.count())]:
            self.list.clear()
            self.list.addItems(names)
        self.list.setVisible(bool(files))
        self.code.setVisible(phase == "waiting")
        if phase == "waiting":
            self.code.setPixmap(rows_pixmap(state.get("qr") or []))
        self.typed.setVisible(resting and not self.paths)
        self.progress.setVisible(moving)
        self.progress.setValue(int(1000 * done / total) if total else 0)
        self.no.setVisible(phase == "asking")
        self.yes.setVisible(phase == "asking" or (resting and (not self.paths or phase != "idle") and state.get("failure") not in ("fichiers", "apps")))
        self.yes.setText(L("Accepter") if phase == "asking" else L("Réessayer") if self.paths else L("Recevoir"))
        self.folder.setVisible(phase == "done" and bool(state.get("photos") or state.get("apps")))
        self.leave.setText(L("Fermer") if resting or phase == "done" else L("Annuler"))
        received = state.get("count") or 0
        title, detail = {
            "waiting": (state.get("code") or "", L("Même Wi-Fi que celui-ci, et Cinevo ouvert.") + "\n" + L("Réglages › De téléphone à téléphone › Recevoir.") + "\n" + L("Scanner ce code, puis accepter.")),
            "asked": (L("{name} regarde la liste. Rien ne part avant son accord.", name=peer), ""),
            "looking": (L("Recherche de l'autre téléphone…"), ""),
            "asking": (L("« {name} » veut vous envoyer {n} fichier(s), {size}.", name=peer, n=len(files), size=size(total)), ""),
            "sending": (L("Envoi à {name}", name=peer), ""), "receiving": (L("Réception depuis {name}", name=peer), ""),
            "done": (L("{n} fichier(s) reçu(s).", n=received) if received else L("Tout est envoyé."), size(total)),
            "refused": (L("L'autre téléphone a refusé."), ""),
        }.get(phase, (L("Tapez le code affiché sur l'autre téléphone.") if not self.paths else "", ""))
        if moving:
            detail = "   ·   ".join(part for part in (size(done) + " / " + size(total), size(state["speed"]) + "/s" if state.get("speed") else "", clock(state["remaining"]) if state.get("remaining") else "") if part)
        if state.get("failure"):
            title = {"code": L("Ce code n'est pas complet, ou il n'est plus valable."), "introuvable": L("Téléphone introuvable. Les deux doivent être sur le même Wi-Fi, avec le code encore affiché."),
                     "place": L("Pas assez de place libre pour recevoir ces fichiers."), "délai": L("Pas de réponse à temps. Recommencez."),
                     "fichiers": L("{n} fichier(s) n'ont pas pu être préparés pour l'envoi.", n=state.get("skipped") or 0),
                     "apps": L("Ce sont des applications Android : un iPhone ne peut pas les installer. Envoyez-les à un Android."),
                     "réseau": L("Impossible d'ouvrir l'envoi sur ce réseau. Vérifiez le Wi-Fi, puis réessayez.")}.get(
                state["failure"], L("La connexion a été coupée. Les fichiers déjà reçus en entier sont gardés."))
        self.title.setText(title)
        self.detail.setText(detail)
        self.detail.setVisible(bool(detail))

    def done(self, result):
        self.timer.stop()
        self.window_.engine.call_async("transfer", lambda _state: None, do="cancel")
        super().done(result)


def choose(window):
    """Choisir des fichiers du PC, puis montrer le code."""
    from PySide6.QtCore import QStandardPaths
    start = QStandardPaths.writableLocation(QStandardPaths.StandardLocation.PicturesLocation) or os.path.expanduser("~")
    paths, _ = QFileDialog.getOpenFileNames(window, L("Envoyer des photos"), start, f"{L('Photos, vidéos et musique')} ({KINDS})")
    if paths:
        NearDialog(window, paths[:200]).open()
