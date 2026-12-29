"""Appareils associés et « Reprise partout », en Wi-Fi local. Le travail (chiffrement, réseau) est fait par le moteur
(faxel.core.link), le même sur les trois systèmes ; ici, on dit seulement quand se réveiller et ce qui est regardé."""

import socket
import time

from PySide6.QtCore import QObject, QTimer, Signal


class DeviceLink(QObject):
    changed = Signal(dict)

    def __init__(self, engine):
        super().__init__()
        self.engine = engine
        self.state = {}
        self._last = ("", 0.0)
        self._timer = QTimer(self)
        self._timer.setInterval(60_000)
        self._timer.timeout.connect(self.sync)
        # Rien à l'ouverture : on se réveille dix secondes après.
        engine.ready.connect(lambda _info: QTimer.singleShot(10_000, self, lambda: self._send(self._wake)))

    @property
    def on(self):
        return bool(self.state.get("on"))

    def _wake(self, _result=None):
        if self.on:
            self.sync()
            self._timer.start()
        else:
            self._timer.stop()

    def _send(self, done=None, **values):
        def answered(result):
            if "peers" in result:
                self.state = result
                self.changed.emit(result)
            if done:
                done(result)
        self.engine.call_async("link", answered, device=socket.gethostname(), **values)

    def refresh(self):
        self._send()

    def set(self, on=None, name=None):
        self._send(self._wake, do="set", on=on, name=name)

    def show_code(self):
        self._send(self._wake, do="code")

    def hide_code(self):
        self._send(do="cancel")

    def forget(self, peer):
        self._send(do="forget", peer=peer)

    def join(self, code, done):
        def answered(result):
            self._wake()
            done(result.get("joined"), result.get("failed") == "code")
        self._send(answered, do="join", code=code)

    def sync(self, done=None):
        if self.on:
            self._send((lambda result: done(result.get("reached") or 0)) if done else None, do="sync")

    def mark(self, values, now):
        """Note où on en est ; tout de suite à la pause ou à la fermeture, sinon toutes les 30 secondes au plus."""
        moment = time.monotonic()
        if not self.on or not now and self._last[0] == values["path"] and moment - self._last[1] < 30:
            return
        self._last = (values["path"], moment)
        self._send((lambda _r: self.sync()) if now else None, do="mark", **values)

    def newer(self, path, duration, since, done):
        if self.on:
            self._send(lambda result: done(result.get("mark")), do="newer", path=path, duration=duration, since=since)
