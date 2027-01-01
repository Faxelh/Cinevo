"""Stabilité : une seule fenêtre de Cinevo à la fois, et un journal des erreurs imprévues."""

import faulthandler
import getpass
import hashlib
import logging
import os
import sys
import threading

from PySide6.QtCore import QObject, Signal
from PySide6.QtNetwork import QLocalServer, QLocalSocket

_crash_file = None


class SingleInstance(QObject):
    """Deux Cinevo ouverts ensemble abîmeraient la bibliothèque et les connexions du navigateur :
    le deuxième ramène le premier devant, puis se ferme."""
    activated = Signal()

    def __init__(self, name=None):
        super().__init__()
        from .engine import data_dir
        if name is None:
            name = "cinevo-" + hashlib.sha256(f"{getpass.getuser()}|{data_dir()}".encode()).hexdigest()[:16]
        self.server = None
        socket = QLocalSocket()
        socket.connectToServer(name)
        self.first = not socket.waitForConnected(400)
        if not self.first:
            socket.disconnectFromServer()
            return
        QLocalServer.removeServer(name)
        self.server = QLocalServer(self)
        self.server.setSocketOptions(QLocalServer.SocketOption.UserAccessOption)
        self.server.newConnection.connect(self._again)
        self.server.listen(name)

    def release(self):
        """Laisse la place à la fenêtre qui va s'ouvrir (redémarrage)."""
        if self.server:
            self.server.close()
            self.server = None

    def _again(self):
        while self.server.hasPendingConnections():
            self.server.nextPendingConnection().deleteLater()
        self.activated.emit()


class StartGuard:
    """Démarrage protégé : si Cinevo s'est fermé deux fois de suite juste après l'ouverture, la troisième repart
    sans l'accélération graphique du navigateur ni la place de la fenêtre, causes les plus fréquentes."""
    KEY = "startPending"

    def __init__(self):
        from PySide6.QtCore import QSettings
        self.settings = QSettings()
        self.pending = int(self.settings.value(self.KEY, 0) or 0)
        self.safe = self.pending >= 2
        if self.safe:
            flags = os.environ.get("QTWEBENGINE_CHROMIUM_FLAGS", "")
            os.environ["QTWEBENGINE_CHROMIUM_FLAGS"] = (flags + " --disable-gpu --disable-gpu-compositing").strip()
            self.settings.remove("geometry")

    def begin(self):
        self.settings.setValue(self.KEY, 1 if self.safe else self.pending + 1)
        self.settings.sync()

    def calm(self):
        """Tout va bien : ouvert depuis assez longtemps, ou fermé normalement."""
        self.settings.setValue(self.KEY, 0)
        self.settings.sync()

    @staticmethod
    def details():
        from .engine import data_dir
        try:
            with open(os.path.join(data_dir(), "plantages.txt"), encoding="utf-8", errors="replace") as file:
                return file.read()[-20_000:].strip()
        except OSError:
            return ""


def install_logs():
    """Une erreur dans un bouton est notée dans plantages.txt au lieu de disparaître."""
    global _crash_file
    from .engine import data_dir
    try:
        os.makedirs(data_dir(), exist_ok=True)
        path = os.path.join(data_dir(), "plantages.txt")
        if os.path.exists(path) and os.path.getsize(path) > 1_000_000:
            os.remove(path)
        _crash_file = open(path, "a", encoding="utf-8")  # noqa: SIM115 (gardé ouvert pour faulthandler)
        faulthandler.enable(_crash_file)
    except OSError:
        return
    log = logging.getLogger("cinevo.plantage")
    log.propagate = True
    handler = logging.StreamHandler(_crash_file)
    handler.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
    log.addHandler(handler)

    def hook(kind, value, trace):
        log.error("Erreur imprévue", exc_info=(kind, value, trace))
    sys.excepthook = hook
    threading.excepthook = lambda args: hook(args.exc_type, args.exc_value, args.exc_traceback)
