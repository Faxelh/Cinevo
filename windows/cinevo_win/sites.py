"""Sites proposés dans Cinevo : tous s'ouvrent dans le navigateur intégré, abonnements compris
(Netflix, Prime Video…). Leurs vidéos sont verrouillées par DRM : on s'y connecte et on choisit ici,
puis la lecture se fait dans le navigateur de l'ordinateur."""

from PySide6.QtCore import QRect, Qt, QUrl
from PySide6.QtGui import QColor, QDesktopServices, QFont, QIcon, QPainter, QPixmap

SITES = [("YouTube", "https://m.youtube.com", "#E11D2E"), ("Facebook", "https://www.facebook.com", "#1877F2"),
         ("TikTok", "https://www.tiktok.com", "#0F9BA8"), ("Instagram", "https://www.instagram.com", "#D6336C"),
         ("X", "https://x.com", "#3F4654"), ("Threads", "https://www.threads.com", "#6B7280"),
         ("Vimeo", "https://vimeo.com", "#0E9AC4"), ("Dailymotion", "https://www.dailymotion.com", "#4B5BD7"),
         ("Pinterest", "https://www.pinterest.com", "#C8102E"), ("SoundCloud", "https://soundcloud.com", "#EA580C"),
         ("Twitch", "https://www.twitch.tv", "#7C3AED"), ("Reddit", "https://www.reddit.com", "#E8590C")]

# (nom, adresse, couleur, domaines)
SERVICES = [("Netflix", "https://www.netflix.com", "#B91C1C", ("netflix.com",)),
            ("Prime Video", "https://www.primevideo.com", "#0369A1", ("primevideo.com",)),
            ("Disney+", "https://www.disneyplus.com", "#1E40AF", ("disneyplus.com",)),
            ("Canal+", "https://www.canalplus.com", "#27272A", ("canalplus.com",)),
            ("Apple TV", "https://tv.apple.com", "#52525B", ("tv.apple.com",)),
            ("HBO Max", "https://www.hbomax.com", "#6D28D9", ("hbomax.com", "max.com")),
            ("Paramount+", "https://www.paramountplus.com", "#2563EB", ("paramountplus.com",)),
            ("Crunchyroll", "https://www.crunchyroll.com", "#EA580C", ("crunchyroll.com",))]


def service_for(address):
    """L'abonnement auquel appartient une adresse, ou None."""
    host = (QUrl(address).host() or "").lower()
    for service in SERVICES:
        if any(host == d or host.endswith("." + d) for d in service[3]):
            return service
    return None


def is_watch_page(address):
    """Vrai sur la page de lecture d'un abonnement (pas sur l'accueil, la connexion ou le catalogue)."""
    if not service_for(address):
        return False
    parts = [p for p in QUrl(address).path().lower().split("/") if p]
    return any(p in ("watch", "play", "player") for p in parts)


def open_outside(address):
    QDesktopServices.openUrl(QUrl(address))


def badge(name, color, side=48):
    """Pastille de couleur avec l'initiale du site (aucun logo de marque)."""
    pixmap = QPixmap(side, side)
    pixmap.fill(Qt.GlobalColor.transparent)
    painter = QPainter(pixmap)
    painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    painter.setPen(Qt.PenStyle.NoPen)
    painter.setBrush(QColor(color))
    painter.drawRoundedRect(0, 0, side, side, side * 0.29, side * 0.29)
    font = QFont("Segoe UI")
    font.setPixelSize(int(side * 0.56))
    font.setBold(True)
    painter.setFont(font)
    painter.setPen(QColor("white"))
    painter.drawText(QRect(0, 0, side, side), Qt.AlignmentFlag.AlignCenter, name[0])
    painter.end()
    return QIcon(pixmap)
