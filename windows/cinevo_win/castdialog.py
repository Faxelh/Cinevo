"""Regarder sur la TV (Google Cast) : choisir l'appareil, puis la télécommande. Le moteur (cast.py) parle à la TV."""

from PySide6.QtCore import QSettings, Qt, QTimer
from PySide6.QtWidgets import (QComboBox, QDialog, QFormLayout, QHBoxLayout, QLabel, QListWidget, QPushButton, QSlider,
                               QVBoxLayout, QWidget)

from .i18n import L


def clock(seconds):
    seconds = int(max(0, seconds))
    return f"{seconds // 3600}:{seconds // 60 % 60:02d}:{seconds % 60:02d}" if seconds >= 3600 else f"{seconds // 60}:{seconds % 60:02d}"


class CastDialog(QDialog):
    def __init__(self, video, engine):
        super().__init__(video)
        self.video, self.engine = video, engine
        self.state, self.devices, self._asking, self._searching, self._painting = {"phase": "idle"}, [], False, False, False
        self._last = {}
        self.setWindowTitle(L("Regarder sur la TV"))
        self.setMinimumWidth(500)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(24, 22, 24, 20)
        layout.setSpacing(12)
        self.status = QLabel()
        self.status.setWordWrap(True)
        self.status.setStyleSheet("font-weight:600;")
        layout.addWidget(self.status)

        self.chooser = QWidget()
        box = QVBoxLayout(self.chooser)
        box.setContentsMargins(0, 0, 0, 0)
        self.list = QListWidget()
        self.list.setMinimumHeight(130)
        self.list.itemActivated.connect(self._start)
        self.list.itemClicked.connect(self._start)
        self.again = QPushButton(L("Chercher à nouveau"))
        self.again.clicked.connect(self.search)
        box.addWidget(self.list)
        box.addWidget(self.again)
        layout.addWidget(self.chooser)

        self.remote = QWidget()
        box = QVBoxLayout(self.remote)
        box.setContentsMargins(0, 0, 0, 0)
        box.setSpacing(10)
        self.title = QLabel()
        self.title.setWordWrap(True)
        box.addWidget(self.title)
        self.seek = QSlider(Qt.Orientation.Horizontal)
        self.seek.sliderReleased.connect(lambda: self.order("seek", self.seek.value()))
        self.time = QLabel()
        box.addWidget(self.seek)
        box.addWidget(self.time, 0, Qt.AlignmentFlag.AlignRight)
        row = QHBoxLayout()
        self.keys = {}
        for name, text, tip, action in (
                ("previous", "⏮", L("Vidéo précédente"), lambda: self.order("previous")),
                ("back", "−10 s", L("Reculer de 10 s"), lambda: self.order("seek", max(0, self.state.get("position", 0) - 10))),
                ("play", "⏯", L("Lecture / pause"), lambda: self.order("pause" if self.state.get("state") == "PLAYING" else "play")),
                ("forward", "+10 s", L("Avancer de 10 s"), lambda: self.order("seek", self.state.get("position", 0) + 10)),
                ("next", "⏭", L("Vidéo suivante"), lambda: self.order("next"))):
            button = QPushButton(text)
            button.setToolTip(tip)
            button.setAccessibleName(tip)
            button.setMinimumHeight(40)
            button.setStyleSheet("font-size:16px;")
            button.clicked.connect(lambda _c=False, run=action: run())
            self.keys[name] = button
            row.addWidget(button, 1)
        box.addLayout(row)
        form = QFormLayout()
        sound = QHBoxLayout()
        self.mute = QPushButton()
        self.mute.clicked.connect(lambda: self.order("mute", not self.state.get("muted")))
        self.volume = QSlider(Qt.Orientation.Horizontal)
        self.volume.setRange(0, 100)
        self.volume.sliderReleased.connect(lambda: self.order("volume", self.volume.value() / 100))
        sound.addWidget(self.volume, 1)
        sound.addWidget(self.mute)
        form.addRow(L("Volume de la TV"), sound)
        self.choices = {}
        for key, label, order in (("subtitles", L("Sous-titres"), "subtitle"), ("audio", L("Piste audio"), "audio"), ("repeat", L("Répétition"), "repeat")):
            combo = QComboBox()
            combo.activated.connect(lambda _i, c=combo, o=order: self.order(o, c.currentData()))
            form.addRow(label, combo)
            self.choices[key] = combo
        self.form = form
        box.addLayout(form)
        self.queue = QListWidget()
        self.queue.setMaximumHeight(150)
        self.queue.itemDoubleClicked.connect(lambda item: self.order("jump", self.queue.row(item)))
        self.drop = QPushButton(L("Retirer de la file"))
        self.drop.clicked.connect(self._drop)
        box.addWidget(self.queue)
        box.addWidget(self.drop)
        layout.addWidget(self.remote)
        self.end = QPushButton(L("Arrêter la diffusion"))
        self.end.clicked.connect(lambda: self.stop())
        layout.addWidget(self.end)
        hint = QLabel(L("La TV et le PC sont sur le même réseau. Gardez Cinevo ouvert : c'est lui qui envoie la vidéo. Si Windows demande d'autoriser "
                        "l'accès au réseau, acceptez pour les réseaux privés. Le Coffre n'est jamais envoyé."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        layout.addWidget(hint)
        self._timer = QTimer(self)
        self._timer.setInterval(1000)
        self._timer.timeout.connect(self._tick)
        self._paint()

    @property
    def active(self):
        return self.state.get("phase") in ("connecting", "casting")

    def showEvent(self, event):
        super().showEvent(event)
        if not self.active:
            self.search()

    def search(self):
        if self._searching:
            return
        self._searching = True
        self._paint()

        def done(result):
            self._searching = False
            self.devices = result.get("devices") or []
            self.list.clear()
            self.list.addItems([device["name"] for device in self.devices])
            self._paint()
        self.engine.call_async("cast", done, do="find")

    def _start(self, item):
        row = self.list.row(item)
        if self.active or not 0 <= row < len(self.devices):
            return
        device, video = self.devices[row], self.video
        video.player.pause()
        self.state = {"phase": "connecting", "name": device["name"]}
        self._paint()
        values = dict(do="start", host=device["host"], name=device["name"], index=video.index, position=video.player.position() / 1000,
                      items=[{"path": path, "title": video.titles.get(path)} for path in video.files], delay=video.delay,
                      auto=QSettings().value("autoSubtitles", True, type=bool), subtitle=video.subtitle_path or "")
        if video.second_cues and video.second_path:
            values["second"] = video.second_path
        self.engine.call_async("cast", self._take, **values)
        self._timer.start()

    def order(self, what, value=None):
        self.engine.call_async("cast", self._take, do=what, value=value)

    def _drop(self):
        row = self.queue.currentRow()
        if row >= 0 and row != self.state.get("index"):
            self.order("remove", row)

    def _tick(self):
        if not self._asking:
            self._asking = True

            def done(result):
                self._asking = False
                self._take(result)
            self.engine.call_async("cast", done, do="status")

    def _take(self, result):
        if not self.active or "phase" not in result:
            return
        before, self.state = self.state, result
        if result["phase"] not in ("connecting", "casting"):
            self._timer.stop()
            if before.get("phase") == "casting":
                self._resume(before)
        self._paint()

    def stop(self, back=True):
        """Retour dans Cinevo, à l'endroit où en était la TV."""
        if not self.active:
            return
        before, self.state = self.state, {"phase": "idle"}
        self._timer.stop()
        self.engine.call_async("cast", lambda _r: None, do="stop")
        if back and before.get("phase") == "casting":
            self._resume(before)
        self._paint()

    def _resume(self, state):
        queue, index, video = state.get("queue") or [], state.get("index") or 0, self.video
        path = queue[index]["path"] if index < len(queue) else ""
        if path not in video.files:
            return
        if video.files.index(path) != video.index:
            video.play_index(video.files.index(path))
        if state.get("position", 0) > 1:
            video._go(int(state["position"] * 1000))

    def _paint(self):
        state, active = self.state, self.active
        casting = state.get("phase") == "casting"
        self.chooser.setVisible(not active)
        self.again.setEnabled(not self._searching)
        self.remote.setVisible(casting)
        self.end.setVisible(active)
        name = state.get("name") or ""
        self.status.setText(
            L("Sur {name}", name=name) if casting else L("Connexion à {name}…", name=name) if active else
            {"format": L("La TV ne sait pas lire cette vidéo."), "pris": L("La diffusion a été arrêtée sur la TV.")}.get(
                state.get("failure"), L("La connexion avec la TV est coupée.")) if state.get("phase") == "failed" else
            L("Recherche des TV…") if self._searching else
            "" if self.devices else L("Aucune TV avec Google Cast trouvée. Vérifiez qu'elle est allumée et sur le même Wi-Fi."))
        self.status.setVisible(bool(self.status.text()))
        if not casting:
            return
        queue, index = state.get("queue") or [], state.get("index") or 0
        self.title.setText(queue[index]["title"] if index < len(queue) else "")
        if not self.seek.isSliderDown():
            self.seek.setRange(0, max(1, int(state.get("duration") or 1)))
            self.seek.setValue(int(state.get("position") or 0))
        if not self.volume.isSliderDown():
            self.volume.setValue(round((state.get("volume") or 0) * 100))
        self.time.setText(f"{clock(state.get('position') or 0)} / {clock(state.get('duration') or 0)}")
        self.mute.setText(L("Remettre le son") if state.get("muted") else L("Couper le son"))
        self.keys["previous"].setEnabled(index > 0)
        self.keys["next"].setEnabled(index + 1 < len(queue))
        # Les listes ne sont refaites que si elles changent : sinon, un menu ouvert se refermerait chaque seconde.
        shown = {"subtitles": [(0, L("Désactivés"), False)] + [(t["id"], t["name"], t["on"]) for t in state.get("subtitles") or []],
                 "audio": [(t["id"], t["name"], t["on"]) for t in state.get("audio") or []],
                 "repeat": [(key, text, key == state.get("repeat")) for key, text in (("off", L("Aucune")), ("one", L("Cette vidéo")), ("all", L("Toute la liste")))]}
        for key, combo in self.choices.items():
            self.form.setRowVisible(combo, key == "repeat" or len(shown[key]) > 1)
            if self._last.get(key) != shown[key]:
                combo.clear()
                for ident, text, _on in shown[key]:
                    combo.addItem(text, ident)
                combo.setCurrentIndex(next((n for n, item in enumerate(shown[key]) if item[2]), 0))
        titles = [("▶  " if n == index else "     ") + item["title"] for n, item in enumerate(queue)]
        if self._last.get("queue") != titles:
            self.queue.clear()
            self.queue.addItems(titles)
        self.queue.setVisible(len(queue) > 1)
        self.drop.setVisible(len(queue) > 1)
        self._last = {**shown, "queue": titles}
