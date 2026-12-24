"""Mes appareils : Cinevo Connect, le lien entre le téléphone et ce PC (QR code, réseau local)."""

from PySide6.QtCore import Qt
from PySide6.QtGui import QColor, QImage, QPixmap
from PySide6.QtWidgets import QApplication, QFrame, QHBoxLayout, QLabel, QPushButton, QVBoxLayout, QWidget

from ..connect import Connect
from ..i18n import L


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
        layout = QVBoxLayout(self)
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

    def release(self):
        self.connect_.stop()
