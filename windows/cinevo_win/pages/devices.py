"""Mes appareils : Cinevo Connect, le lien entre le téléphone et ce PC (QR code, réseau local)."""

from PySide6.QtCore import Qt, QTimer
from PySide6.QtGui import QColor, QImage, QPixmap
from PySide6.QtWidgets import QApplication, QCheckBox, QFrame, QHBoxLayout, QLabel, QLineEdit, QPushButton, QScrollArea, QVBoxLayout, QWidget

from ..connect import Connect
from ..i18n import L
from . import near as near_page


def qr_pixmap(text, side=260):
    from ..vendor import segno
    rows = [bytes(row) for row in segno.make(text, micro=False, error="m").matrix_iter(border=4)]
    image = QImage(len(rows), len(rows), QImage.Format.Format_RGB32)
    for y, row in enumerate(rows):
        for x, dark in enumerate(row):
            image.setPixelColor(x, y, QColor("black" if dark else "white"))
    scale = max(1, side // len(rows))
    return QPixmap.fromImage(image.scaled(len(rows) * scale, len(rows) * scale))


class DevicesPage(QWidget):
    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.setObjectName("page")
        self.connect_ = Connect(window.engine)
        self.connect_.received.connect(self._received)
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        inside = QWidget()
        inside.setObjectName("page")
        scroll.setWidget(inside)
        outer.addWidget(scroll)
        layout = QVBoxLayout(inside)
        layout.setContentsMargins(28, 22, 28, 22)
        layout.setSpacing(12)
        title = QLabel(L("Mes appareils"))
        title.setObjectName("title")
        layout.addWidget(title)
        intro = QLabel(L("Reliez votre iPhone ou votre Android à ce PC : envoyez-lui des liens à télécharger, "
                         "et regardez ou récupérez les vidéos du PC sur le téléphone. Sans compte, sans câble."))
        intro.setObjectName("subtitle")
        intro.setWordWrap(True)
        layout.addWidget(intro)

        card = QFrame()
        card.setObjectName("card")
        row = QHBoxLayout(card)
        row.setContentsMargins(22, 22, 22, 22)
        row.setSpacing(26)
        self.code = QLabel()
        self.code.setFixedSize(280, 280)
        self.code.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.code.setStyleSheet("background:white; border-radius:18px; color:#5F6270;")
        row.addWidget(self.code)
        side = QVBoxLayout()
        side.setSpacing(10)
        steps = QLabel("<br><br>".join((
            "<b>1.</b> " + L("Le téléphone et le PC doivent être sur le même Wi-Fi."),
            "<b>2.</b> " + L("Activez Cinevo Connect. Si Windows demande une autorisation réseau, acceptez pour les réseaux privés."),
            "<b>3.</b> " + L("Visez le code avec l'appareil photo du téléphone et ouvrez le lien."))))
        steps.setWordWrap(True)
        side.addWidget(steps)
        self.address = QLabel()
        self.address.setObjectName("subtitle")
        self.address.setWordWrap(True)
        self.address.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        side.addWidget(self.address)
        side.addStretch(1)
        buttons = QHBoxLayout()
        self.toggle = QPushButton()
        self.toggle.setObjectName("primary")
        self.toggle.clicked.connect(self._toggle)
        self.copy = QPushButton(L("Copier l'adresse"))
        self.copy.clicked.connect(lambda: QApplication.clipboard().setText(self.connect_.url()))
        buttons.addWidget(self.toggle)
        buttons.addWidget(self.copy)
        buttons.addStretch(1)
        side.addLayout(buttons)
        row.addLayout(side, 1)
        layout.addWidget(card)
        safety = QLabel(L("Éteint par défaut. L'adresse contient un code secret, renouvelé à chaque activation : ne la partagez "
                          "pas, et n'activez Connect que sur un Wi-Fi de confiance. Le Coffre n'est jamais visible."))
        safety.setObjectName("subtitle")
        safety.setWordWrap(True)
        layout.addWidget(safety)
        # Envoi direct, avec le même code que les téléphones.
        head = QLabel(L("Photos, vidéos et musique"))
        head.setStyleSheet("font-size:17px; font-weight:700; margin-top:14px;")
        layout.addWidget(head)
        near = QFrame()
        near.setObjectName("card")
        box = QVBoxLayout(near)
        box.setContentsMargins(22, 18, 22, 18)
        box.setSpacing(12)
        text = QLabel(L("Envoyez des photos, des vidéos et de la musique de ce PC vers un téléphone, ou recevez les siennes. Même Wi-Fi, sans Internet ni compte, et rien ne part sans accord."))
        text.setObjectName("subtitle")
        text.setWordWrap(True)
        box.addWidget(text)
        line = QHBoxLayout()
        send, receive = QPushButton(L("Envoyer des fichiers…")), QPushButton(L("Recevoir"))
        send.setObjectName("primary")
        send.clicked.connect(lambda: near_page.choose(window))
        receive.clicked.connect(lambda: near_page.NearDialog(window).open())
        line.addWidget(send)
        line.addWidget(receive)
        line.addStretch(1)
        box.addLayout(line)
        layout.addWidget(near)
        self.link_place = QVBoxLayout()
        layout.addLayout(self.link_place)
        layout.addStretch(1)
        self._paint()

    def _paint(self):
        on = self.connect_.running
        self.toggle.setText(L("Désactiver") if on else L("Activer Cinevo Connect"))
        self.copy.setVisible(on)
        self.address.setText(self.connect_.url() if on else "")
        if on:
            self.code.setPixmap(qr_pixmap(self.connect_.url()))
        else:
            self.code.setPixmap(QPixmap())
            self.code.setText(L("Désactivé"))

    def _toggle(self):
        if self.connect_.running:
            self.connect_.stop()
        else:
            try:
                self.connect_.start()
            except OSError as error:
                self.window_.toast(L("Échec : {error}", error=error))
        self._paint()

    def _received(self, url, media):
        from PySide6.QtCore import QSettings
        quality = QSettings().value("defaultQuality", "1080p") if media == "video" else None
        self.window_.engine.download(url, media, quality)
        self.window_.toast(L("Lien reçu du téléphone : téléchargement lancé."))

    # -- appareils associés, « Reprise partout » -------------------------------

    def add_link(self, link):
        self.link = link
        head = QLabel(L("Reprise partout"))
        head.setStyleSheet("font-size:17px; font-weight:700; margin-top:14px;")
        self.link_place.addWidget(head)
        card = QFrame()
        card.setObjectName("card")
        box = QVBoxLayout(card)
        box.setContentsMargins(22, 18, 22, 18)
        box.setSpacing(10)
        self.link_on = QCheckBox(L("Continuer les vidéos d'un appareil à l'autre"))
        self.link_on.toggled.connect(lambda on: link.set(on=on))
        box.addWidget(self.link_on)
        hint = QLabel(L("Commencez une vidéo sur un appareil et continuez-la sur l'autre, au même endroit, avec la même langue et les mêmes sous-titres. La vidéo doit être sur les deux appareils, avec le même nom."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        box.addWidget(hint)
        self.link_body = QWidget()
        body = QVBoxLayout(self.link_body)
        body.setContentsMargins(0, 0, 0, 0)
        body.setSpacing(10)
        self.link_peers = QVBoxLayout()
        body.addLayout(self.link_peers)
        row = QHBoxLayout()
        self.link_show = QPushButton(L("Afficher un code"))
        self.link_show.clicked.connect(lambda: link.show_code())
        self.link_sync = QPushButton(L("Synchroniser maintenant"))
        self.link_sync.clicked.connect(lambda: link.sync(lambda count: self.window_.toast(
            L("Synchronisé.") if count else L("Aucun appareil trouvé. Ouvrez Cinevo sur l'autre appareil, sur le même Wi-Fi."))))
        row.addWidget(self.link_show)
        row.addWidget(self.link_sync)
        row.addStretch(1)
        body.addLayout(row)
        self.link_code = QLabel()
        self.link_code.setStyleSheet("font-size:26px; font-weight:700; font-family:Consolas, monospace; letter-spacing:2px;")
        self.link_code.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.link_code_hint = QLabel()
        self.link_code_hint.setObjectName("subtitle")
        body.addWidget(self.link_code)
        body.addWidget(self.link_code_hint)
        typing = QHBoxLayout()
        self.link_typed = QLineEdit()
        self.link_typed.setPlaceholderText(L("Code de l'autre appareil"))
        self.link_typed.setFixedWidth(270)
        self.link_typed.textEdited.connect(self._dashes)
        self.link_typed.returnPressed.connect(self._join)
        self.link_join = QPushButton(L("Associer"))
        self.link_join.setEnabled(False)
        self.link_join.clicked.connect(self._join)
        typing.addWidget(self.link_typed)
        typing.addWidget(self.link_join)
        typing.addStretch(1)
        body.addLayout(typing)
        note = QLabel(L("Les deux appareils doivent être sur le même Wi-Fi, avec Cinevo ouvert. Les échanges sont chiffrés et ne passent par aucun serveur. Le Coffre n'est jamais partagé."))
        note.setObjectName("subtitle")
        note.setWordWrap(True)
        body.addWidget(note)
        box.addWidget(self.link_body)
        self.link_place.addWidget(card)
        self._shown_peers = None
        self._link_timer = QTimer(self)
        self._link_timer.setInterval(2000)
        self._link_timer.timeout.connect(link.refresh)
        link.changed.connect(self._paint_link)
        self._paint_link(link.state)

    def _dashes(self, text):
        """Les tirets se mettent tout seuls, tous les quatre signes."""
        signs = "".join(c for c in text.upper() if c.isalnum())[:16]
        self.link_typed.setText("-".join(signs[i:i + 4] for i in range(0, len(signs), 4)))
        self.link_join.setEnabled(len(signs) == 16)

    def _join(self):
        if not self.link_join.isEnabled():
            return
        self.link_join.setEnabled(False)

        def done(name, bad):
            self.link_join.setEnabled(True)
            if name:
                self.link_typed.clear()
                self.link_join.setEnabled(False)
            self.window_.toast(L("Associé à « {name} ».", name=name) if name else L("Ce code n'est pas complet.") if bad else
                               L("Appareil introuvable. Vérifiez le code, le Wi-Fi, et que Cinevo est ouvert sur l'autre appareil."))
        self.link.join(self.link_typed.text(), done)

    def _paint_link(self, state):
        self.link_on.blockSignals(True)
        self.link_on.setChecked(bool(state.get("on")))
        self.link_on.blockSignals(False)
        self.link_body.setVisible(bool(state.get("on")))
        code = state.get("code") or ""
        self.link_code.setText(code)
        for label in (self.link_code, self.link_code_hint):
            label.setVisible(bool(code))
        self.link_show.setVisible(not code)
        self.link_code_hint.setText(L("Tapez ce code sur l'autre appareil. Il sert une seule fois, pendant {n} min.", n=max(1, (state.get("code_left", 0) + 59) // 60)))
        peers = state.get("peers") or []
        self.link_sync.setVisible(bool(peers))
        if [(p["id"], p["name"]) for p in peers] == self._shown_peers:
            return
        self._shown_peers = [(p["id"], p["name"]) for p in peers]
        while self.link_peers.count():
            self.link_peers.takeAt(0).widget().deleteLater()
        for peer in peers or [None]:
            line = QWidget()
            row = QHBoxLayout(line)
            row.setContentsMargins(0, 0, 0, 0)
            name = QLabel(peer["name"] if peer else L("Aucun appareil associé."))
            name.setTextFormat(Qt.TextFormat.PlainText)
            row.addWidget(name)
            if peer:
                forget = QPushButton(L("Oublier"))
                forget.clicked.connect(lambda _c=False, ident=peer["id"]: self.link.forget(ident))
                row.addWidget(forget)
            row.addStretch(1)
            self.link_peers.addWidget(line)

    def showEvent(self, event):
        super().showEvent(event)
        if hasattr(self, "link"):
            self.link.refresh()
            self._link_timer.start()

    def hideEvent(self, event):
        super().hideEvent(event)
        if hasattr(self, "link"):
            self._link_timer.stop()
            if self.link.state.get("code"):
                self.link.hide_code()

    def release(self):
        self.connect_.stop()
