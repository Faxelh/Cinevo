"""Séance à deux : la même vidéo au même instant sur deux appareils du même Wi-Fi.

Le moteur (faxel.core.party) décide ; ici, on lui dit deux fois par seconde ce que fait le lecteur, et on lui obéit."""

from PySide6.QtCore import QTimer, Qt
from PySide6.QtMultimedia import QMediaPlayer
from PySide6.QtWidgets import QDialog, QHBoxLayout, QLabel, QLineEdit, QPushButton, QVBoxLayout

from .i18n import L

PLAYING = QMediaPlayer.PlaybackState.PlayingState


class PartyDialog(QDialog):
    def __init__(self, video, engine):
        super().__init__(video)
        self.video, self.engine = video, engine
        self.state, self._asking = {}, False
        self.setWindowTitle(L("Séance à deux"))
        self.setMinimumWidth(460)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(24, 22, 24, 20)
        layout.setSpacing(12)
        self.status = QLabel()
        self.status.setWordWrap(True)
        self.code = QLabel()
        self.code.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.code.setStyleSheet("font-size:26px; font-weight:700; font-family:Consolas, monospace; letter-spacing:2px;")
        self.code.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.start = QPushButton(L("Ouvrir une séance"))
        self.start.setObjectName("primary")
        self.start.clicked.connect(self._open)
        self.quit = QPushButton(L("Quitter la séance"))
        self.quit.clicked.connect(self.leave)
        self.typed = QLineEdit()
        self.typed.setPlaceholderText(L("Code de l'autre appareil"))
        self.typed.textEdited.connect(self._dashes)
        self.typed.returnPressed.connect(self._join)
        self.enter = QPushButton(L("Rejoindre"))
        self.enter.setEnabled(False)
        self.enter.clicked.connect(self._join)
        row = QHBoxLayout()
        row.addWidget(self.typed, 1)
        row.addWidget(self.enter)
        hint = QLabel(L("Les deux appareils ont la même vidéo et sont sur le même Wi-Fi. Lecture, pause et avance se font ensemble. "
                        "Seuls ces ordres circulent, chiffrés : ni image, ni son, ni nom de fichier."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        for item in (self.status, self.start, self.code):
            layout.addWidget(item)
        layout.addLayout(row)
        layout.addWidget(self.quit)
        layout.addWidget(hint)
        self._timer = QTimer(self)
        self._timer.setInterval(500)
        self._timer.timeout.connect(self._tick)
        self._paint({})

    def _dashes(self, text):
        signs = "".join(c for c in text.upper() if c.isalnum())[:16]
        self.typed.setText("-".join(signs[i:i + 4] for i in range(0, len(signs), 4)))
        self.enter.setEnabled(len(signs) == 16)

    def _send(self, done=None, **values):
        def answered(result):
            if "together" in result:
                if result["together"] and not self.state.get("together"):
                    self.video._flash(L("Vous regardez à deux."))
                    self.hide()
                self._paint(result)
            if done:
                done(result)
        self.engine.call_async("party", answered, **values)

    def _paint(self, state, message=""):
        self.state = state
        together, code = state.get("together"), state.get("code") or ""
        self.code.setText(code)
        self.code.setVisible(bool(code))
        self.start.setVisible(not together and not code)
        self.typed.setVisible(not together)
        self.enter.setVisible(not together)
        self.quit.setVisible(bool(together or code))
        self.status.setText(message or (L("Vous regardez à deux.") if state.get("same") else L("Connexion…") if state.get("waiting") else
                                        L("Ouvrez la même vidéo sur les deux appareils.") if together else
                                        L("Donnez ce code à l'autre personne. Il sert une seule fois.") if code else ""))
        self.status.setVisible(bool(self.status.text()))

    def _open(self):
        def done(result):
            if result.get("ok"):
                self._timer.start()
            else:
                self._paint(self.state, L("Impossible d'ouvrir une séance. Vérifiez le Wi-Fi."))
        self._send(done, do="open")

    def _join(self):
        if not self.enter.isEnabled():
            return
        self.enter.setEnabled(False)

        def done(result):
            self.enter.setEnabled(True)
            if result.get("failed"):
                self._paint(self.state, L("Ce code n'est pas complet.") if result["failed"] == "code" else L("Séance introuvable. Vérifiez le code et le Wi-Fi."))
            else:
                self.typed.clear()
                self._timer.start()
        self._send(done, do="join", code=self.typed.text())

    def leave(self):
        if self._timer.isActive() or self.state.get("together") or self.state.get("code"):
            self._timer.stop()
            self._send(do="leave")

    def _tick(self):
        if self._asking:
            return
        player, path = self.video.player, self.video.current()
        if not path:
            self.leave()
            return
        self._asking = True

        def done(result):
            self._asking = False
            order = result.get("order")
            if order and path == self.video.current():
                target = int(order["position"] * 1000)
                if abs(player.position() - target) > 300:
                    self.video._go(target)
                if order["playing"] != (player.playbackState() == PLAYING):
                    player.play() if order["playing"] else player.pause()
            if not result.get("together") and not result.get("code"):
                self._timer.stop()
                if result.get("ended"):
                    self.video._flash(L("La séance à deux est terminée."))
        self._send(done, do="tick", path=path, duration=player.duration() / 1000, playing=player.playbackState() == PLAYING,
                   position=player.position() / 1000)
