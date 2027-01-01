"""« Mon espace » : profil, statistiques, historique de lecture, notes et avis, carte à partager. Sans compte : tout reste sur
l'ordinateur (voir journal.py)."""

import datetime
import os
import platform
import urllib.parse

from PySide6.QtCore import QLocale, QRectF, QSettings, QSize, Qt, QUrl
from PySide6.QtGui import QColor, QDesktopServices, QFont, QGuiApplication, QIcon, QImage, QLinearGradient, QPainter, QPainterPath, QPen, QPixmap
from PySide6.QtWidgets import (QCheckBox, QDialog, QFileDialog, QFrame, QGridLayout, QHBoxLayout, QLabel, QLineEdit, QListWidget,
                               QListWidgetItem, QMessageBox, QPlainTextEdit, QPushButton, QScrollArea, QVBoxLayout, QWidget)

from .. import i18n, theme
from ..i18n import L
from ..journal import recent_days
from ..util import glyph_icon, is_audio, placeholder, rounded
from .discover import Discoveries, IdeasDialog

MAIL, REPO = "kwadioh@gmail.com", "Faxelh/Cinevo"


def spent(seconds):
    """« 3 h 20 min », « 12 min »."""
    minutes = int(seconds // 60)
    if minutes < 1:
        return L("moins d'une minute") if seconds > 0 else L("{n} min", n=0)
    return L("{n} min", n=minutes) if minutes < 60 else L("{h} h {m} min", h=minutes // 60, m=minutes % 60)


def profile():
    settings = QSettings()
    return {key: settings.value("profile/" + key, default) for key, default in (("name", ""), ("pseudo", ""), ("bio", ""), ("photo", ""))}


def portrait(size, progress=None):
    """Photo ronde, ou l'initiale du nom ; `progress` : anneau du niveau autour."""
    data = profile()
    ratio = QGuiApplication.primaryScreen().devicePixelRatio()
    side = int(size * ratio)
    photo = QPixmap(data["photo"]) if data["photo"] else QPixmap()
    if photo.isNull():
        photo = QPixmap(side, side)
        photo.fill(QColor(theme.accent()))
        painter = QPainter(photo)
        painter.setPen(QColor("white"))
        font = QFont(painter.font())
        font.setPixelSize(int(side * .45))
        font.setBold(True)
        painter.setFont(font)
        painter.drawText(photo.rect(), Qt.AlignmentFlag.AlignCenter, (data["name"] or "F")[:1].upper())
        painter.end()
    out = rounded(photo, side, side, side / 2)
    if progress is not None:
        # L'anneau entoure la photo, un peu réduite, dans la même place.
        ring, edge = QPixmap(side, side), side * .035
        ring.fill(Qt.GlobalColor.transparent)
        painter = QPainter(ring)
        painter.setRenderHints(QPainter.RenderHint.Antialiasing | QPainter.RenderHint.SmoothPixmapTransform)
        painter.drawPixmap(QRectF(side * .07, side * .07, side * .86, side * .86), out, QRectF(out.rect()))
        soft, circle = QColor(theme.accent()), QRectF(edge / 2 + 1, edge / 2 + 1, side - edge - 2, side - edge - 2)
        soft.setAlphaF(.25)
        painter.setPen(QPen(soft, edge))
        painter.drawEllipse(circle)
        painter.setPen(QPen(QColor(theme.accent()), edge, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
        painter.drawArc(circle, 90 * 16, int(-360 * 16 * min(1, progress)))
        painter.end()
        out = ring
    out.setDevicePixelRatio(ratio)
    return out


class _Clickable(QLabel):
    def __init__(self, action, tip=""):
        super().__init__()
        self.action = action
        self.setToolTip(tip)
        self.setCursor(Qt.CursorShape.PointingHandCursor)

    def mouseReleaseEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton and self.rect().contains(event.position().toPoint()):
            self.action()


def keep_photo(path):
    old = profile()["photo"]
    QSettings().setValue("profile/photo", path)
    if old and old != path and os.path.dirname(old).endswith("mon-espace") and os.path.exists(old):
        os.remove(old)


def pick_photo(parent):
    path, _ = QFileDialog.getOpenFileName(parent, L("Modifier la photo de profil"), "", "Images (*.png *.jpg *.jpeg *.webp *.bmp)")
    image = QImage(path) if path else QImage()
    if image.isNull():
        return False
    from ..engine import data_dir
    folder = os.path.join(data_dir(), "mon-espace")
    os.makedirs(folder, exist_ok=True)
    # Un nom différent à chaque photo : la nouvelle s'affiche tout de suite.
    target = os.path.join(folder, f"photo-{int(datetime.datetime.now().timestamp())}.jpg")
    image.scaled(600, 600, Qt.AspectRatioMode.KeepAspectRatioByExpanding, Qt.TransformationMode.SmoothTransformation).save(target, "JPG", 90)
    keep_photo(target)
    return True


class _Stars(QWidget):
    """Cinq étoiles à cliquer."""

    def __init__(self, value=0, size=26, editable=True):
        super().__init__()
        self.value, self.side, self.editable = value, size, editable
        self.setFixedSize(size * 5 + 24, size + 6)
        if editable:
            self.setCursor(Qt.CursorShape.PointingHandCursor)

    def mousePressEvent(self, event):
        if self.editable:
            picked = min(5, int(event.position().x() // (self.side + 6)) + 1)
            self.value = 0 if picked == self.value else picked
            self.update()

    def paintEvent(self, _event):
        painter = QPainter(self)
        font = QFont(painter.font())
        font.setPixelSize(self.side)
        painter.setFont(font)
        for k in range(5):
            painter.setPen(QColor("#F5B301") if k < self.value else QColor(theme.colors()["muted"]))
            painter.drawText(QRectF(k * (self.side + 6), 0, self.side + 6, self.height()), Qt.AlignmentFlag.AlignCenter, "★" if k < self.value else "☆")


class _Bars(QWidget):
    """Les sept derniers jours."""

    def __init__(self):
        super().__init__()
        self.setMinimumHeight(150)
        self.values, self.names = [0] * 7, [""] * 7

    def paintEvent(self, _event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        colors, most = theme.colors(), max(60, *self.values)
        step, tall = self.width() / 7, self.height() - 44
        for k, (value, name) in enumerate(zip(self.values, self.names)):
            height = max(5, tall * value / most)
            bar = QRectF(k * step + step * .22, 20 + tall - height, step * .56, height)
            painter.setPen(Qt.PenStyle.NoPen)
            painter.setBrush(QColor(theme.accent() if value > 0 else colors["surface2"]))
            painter.drawRoundedRect(bar, 5, 5)
            painter.setPen(QColor(colors["muted"]))
            if value >= 60:
                painter.drawText(QRectF(k * step, bar.top() - 18, step, 16), Qt.AlignmentFlag.AlignCenter, str(int(value // 60)))
            painter.drawText(QRectF(k * step, self.height() - 20, step, 18), Qt.AlignmentFlag.AlignCenter, name)


class ReviewDialog(QDialog):
    """« Ma note » : étoiles et commentaire."""

    def __init__(self, parent, space, path, title):
        super().__init__(parent)
        self.setWindowTitle(L("Ma note"))
        self.setMinimumWidth(460)
        known = space.reviews.get(path) or {}
        layout = QVBoxLayout(self)
        layout.setSpacing(12)
        name = QLabel(title)
        name.setTextFormat(Qt.TextFormat.PlainText)
        name.setObjectName("section")
        name.setWordWrap(True)
        self.stars = _Stars(known.get("stars", 0), 32)
        self.text = QPlainTextEdit(known.get("text", ""))
        self.text.setPlaceholderText(L("Ce que vous en avez pensé…"))
        note = QLabel(L("Votre avis reste sur cet appareil."))
        note.setObjectName("subtitle")
        account = getattr(parent, "account", None) or getattr(parent.window(), "account", None) if parent else None
        self.share = QCheckBox(L("Partager avec mes amis"))
        self.share.setVisible(bool(account and account.profile) and ".coffre" not in path)
        self.share.toggled.connect(lambda on: note.setText(L("Vos amis verront votre avis.") if on else L("Votre avis reste sur cet appareil.")))
        for widget in (name, self.stars, self.text, self.share, note):
            layout.addWidget(widget)

        def keep():
            text = self.text.toPlainText()[:1000]
            space.review(path, title, self.stars.value, text)
            if self.share.isChecked():
                account.call("post", lambda _r, error: QMessageBox.warning(parent, "Cinevo Pro", error) if error else None,
                             kind="review", title=title, video=not is_audio({"filepath": path, "path": path}), stars=self.stars.value, text=text)
            self.accept()
        row = QHBoxLayout()
        if known:
            remove = QPushButton(L("Retirer ma note"))
            remove.clicked.connect(lambda: [space.review(path, title, 0, ""), self.accept()])
            row.addWidget(remove)
        row.addStretch(1)
        cancel, save = QPushButton(L("Annuler")), QPushButton(L("Enregistrer"))
        cancel.clicked.connect(self.reject)
        save.setObjectName("primary")
        save.clicked.connect(keep)
        row.addWidget(cancel)
        row.addWidget(save)
        layout.addLayout(row)


class ProfileDialog(QDialog):
    def __init__(self, parent):
        super().__init__(parent)
        self.setWindowTitle(L("Modifier le profil"))
        self.setMinimumWidth(440)
        self.data = profile()
        layout = QVBoxLayout(self)
        layout.setSpacing(10)
        top = QHBoxLayout()
        self.photo = QLabel()
        self.photo.setPixmap(portrait(92))
        pick, drop = QPushButton(L("Modifier la photo de profil")), QPushButton(L("Retirer la photo de profil"))
        pick.clicked.connect(self._pick)
        drop.clicked.connect(lambda: self._keep(""))
        side = QVBoxLayout()
        side.addWidget(pick)
        side.addWidget(drop)
        top.addWidget(self.photo)
        top.addLayout(side, 1)
        layout.addLayout(top)
        self.name, self.pseudo, self.bio = QLineEdit(self.data["name"]), QLineEdit(self.data["pseudo"]), QPlainTextEdit(self.data["bio"])
        self.name.setMaxLength(24)
        self.pseudo.setMaxLength(24)
        self.bio.setFixedHeight(80)
        self.bio.setPlaceholderText(L("Quelques mots sur vous"))
        self.count = QLabel()
        self.count.setObjectName("subtitle")
        self.bio.textChanged.connect(self._limit)
        self._limit()
        for label, widget in ((L("Nom du profil"), self.name), (L("Nom d'utilisateur"), self.pseudo), (L("Bio"), self.bio)):
            layout.addWidget(QLabel(label))
            layout.addWidget(widget)
        layout.addWidget(self.count)
        row = QHBoxLayout()
        row.addStretch(1)
        cancel, save = QPushButton(L("Annuler")), QPushButton(L("Enregistrer"))
        cancel.clicked.connect(self.reject)
        save.setObjectName("primary")
        save.clicked.connect(self._save)
        row.addWidget(cancel)
        row.addWidget(save)
        layout.addLayout(row)

    def _limit(self):
        text = self.bio.toPlainText()
        if len(text) > 150:
            self.bio.setPlainText(text[:150])
        self.count.setText(f"{min(150, len(text))}/150")

    def _pick(self):
        if pick_photo(self):
            self.photo.setPixmap(portrait(92))

    def _keep(self, path):
        keep_photo(path)
        self.photo.setPixmap(portrait(92))

    def _save(self):
        settings = QSettings()
        settings.setValue("profile/name", self.name.text().strip())
        settings.setValue("profile/pseudo", "".join(c for c in self.pseudo.text().lower() if c.isalnum() or c in "_."))
        settings.setValue("profile/bio", self.bio.toPlainText().strip())
        self.accept()


class FeedbackDialog(QDialog):
    """« Donner mon avis » : type, note et message, par e-mail ou sur GitHub."""

    def __init__(self, parent, version):
        super().__init__(parent)
        self.setWindowTitle(L("Donner mon avis"))
        self.setMinimumWidth(500)
        self.version, self.kind = version, 1
        layout = QVBoxLayout(self)
        layout.setSpacing(12)
        layout.addWidget(QLabel(L("De quoi s'agit-il ?")))
        grid, self.kinds = QGridLayout(), []
        for k, name in enumerate((L("Signaler un bug"), L("Suggérer une fonction"), L("Compliment"), L("Autre"))):
            button = QPushButton(name)
            button.setCheckable(True)
            button.setMinimumHeight(44)
            button.setStyleSheet(theme.toggle())
            button.clicked.connect(lambda _c=False, i=k: self._pick(i))
            grid.addWidget(button, k // 2, k % 2)
            self.kinds.append(button)
        layout.addLayout(grid)
        self.text = QPlainTextEdit(QSettings().value("feedbackDraft", ""))
        self.text.setPlaceholderText(L("Ce que vous aimez, ce qui manque, un bug…"))
        self.text.textChanged.connect(self._changed)
        self.stars = _Stars(int(QSettings().value("myRating", 0) or 0), 30)
        self.count = QLabel()
        self.count.setObjectName("subtitle")
        note = QLabel(L("Votre message part avec la version de Cinevo et le modèle de l'appareil, rien d'autre. Sur GitHub, il est public."))
        note.setObjectName("subtitle")
        note.setWordWrap(True)
        for widget in (self.text, self.count, self.stars, note):
            layout.addWidget(widget)
        row = QHBoxLayout()
        row.addStretch(1)
        github, mail = QPushButton(L("Publier sur GitHub")), QPushButton(L("Envoyer par e-mail"))
        mail.setObjectName("primary")
        github.clicked.connect(lambda: self._open(f"https://github.com/{REPO}/issues/new?title=%s&body=%s"))
        mail.clicked.connect(lambda: self._open(f"mailto:{MAIL}?subject=%s&body=%s"))
        row.addWidget(github)
        row.addWidget(mail)
        layout.addLayout(row)
        self._pick(1)
        self._changed()

    def _pick(self, index):
        self.kind = index
        for k, button in enumerate(self.kinds):
            button.setChecked(k == index)

    def _changed(self):
        text = self.text.toPlainText()
        self.count.setText(f"{len(text)}/1000")
        QSettings().setValue("feedbackDraft", text[:1000])

    def _open(self, pattern):
        text, stars = self.text.toPlainText().strip()[:1000], self.stars.value
        if not text and not stars:
            return
        QSettings().setValue("myRating", stars)
        subject = "Cinevo · " + self.kinds[self.kind].text() + (f" · {stars}/5" if stars else "")
        body = ("★" * stars + "☆" * (5 - stars) + "\n\n" if stars else "") + text + f"\n\n— Cinevo {self.version} · {platform.system()} {platform.release()}"
        QDesktopServices.openUrl(QUrl.fromEncoded((pattern % (urllib.parse.quote(subject), urllib.parse.quote(body))).encode()))
        self.accept()


def draw_card(space, videos, songs, favorite):
    """L'image partagée : taille fixe, lisible dans une conversation."""
    data, journal = profile(), space.journal
    figures = [(spent(journal.video + journal.audio), L("de lecture en tout")), (L("{n} jour(s)", n=journal.streak(recent_days(366))), L("d'affilée")),
               (str(videos), L("vidéos")), (str(songs), L("morceaux"))]
    height = 1120 - (0 if data["bio"] else 120) - (0 if favorite else 130)
    image = QImage(1080, height, QImage.Format.Format_ARGB32)
    painter = QPainter(image)
    painter.setRenderHints(QPainter.RenderHint.Antialiasing | QPainter.RenderHint.SmoothPixmapTransform | QPainter.RenderHint.TextAntialiasing)
    gradient = QLinearGradient(0, 0, 1080, height)
    gradient.setColorAt(0, QColor(theme.accent()))
    gradient.setColorAt(1, QColor(13, 18, 41))
    painter.fillRect(image.rect(), gradient)

    def write(text, x, y, width, tall, size, bold=False, alpha=255, wrap=False):
        font = QFont(QGuiApplication.font().family())
        font.setPixelSize(size)
        font.setBold(bold)
        painter.setFont(font)
        painter.setPen(QColor(255, 255, 255, alpha))
        flags = Qt.AlignmentFlag.AlignLeft | (Qt.AlignmentFlag.AlignTop if wrap else Qt.AlignmentFlag.AlignVCenter)
        if wrap:
            painter.drawText(QRectF(x, y, width, tall), flags | Qt.TextFlag.TextWordWrap, text)
        else:
            painter.drawText(QRectF(x, y, width, tall), flags, painter.fontMetrics().elidedText(text, Qt.TextElideMode.ElideRight, int(width)))

    circle = QPainterPath()
    circle.addEllipse(72, 72, 230, 230)
    photo = QPixmap(data["photo"]) if data["photo"] else QPixmap()
    if photo.isNull():
        painter.fillPath(circle, QColor(255, 255, 255, 50))
        write((data["name"] or "F")[:1].upper(), 150, 72, 120, 230, 120, True)
    else:
        painter.save()
        painter.setClipPath(circle)
        painter.drawPixmap(72, 72, rounded(photo, 230, 230, 115))
        painter.restore()
    painter.setPen(QPen(QColor("white"), 7))
    painter.drawPath(circle)
    write(data["name"], 344, 100 if data["pseudo"] else 142, 664, 90, 68, True)
    if data["pseudo"]:
        write("@" + data["pseudo"], 344, 196, 664, 60, 42, True, 215)
    y = 356
    if data["bio"]:
        write(data["bio"], 72, y, 936, 110, 38, alpha=230, wrap=True)
        y += 120
    for k, (value, label) in enumerate(figures):
        x, top = 72 + (k % 2) * 483, y + (k // 2) * 190
        painter.setPen(Qt.PenStyle.NoPen)
        painter.setBrush(QColor(255, 255, 255, 36))
        painter.drawRoundedRect(QRectF(x, top, 453, 160), 42, 42)
        write(value, x + 36, top + 20, 390, 74, 54, True)
        write(label, x + 36, top + 92, 390, 48, 34, alpha=215)
    y += 400
    if favorite:
        write(L("Mon titre préféré"), 72, y, 936, 44, 34, True, 205)
        write(favorite, 72, y + 46, 936, 64, 46, True)
    write("Cinevo · github.com/" + REPO, 72, height - 92, 936, 50, 34, True, 215)
    painter.end()
    return image


class CardDialog(QDialog):
    def __init__(self, window, space):
        super().__init__(window)
        self.window_, self.space = window, space
        self.setWindowTitle(L("Ma carte à partager"))
        layout = QVBoxLayout(self)
        self.view = QLabel()
        self.view.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.titles = QCheckBox(L("Montrer mon titre préféré"))
        self.titles.toggled.connect(lambda _on: self._draw())
        note = QLabel(L("Rien n'est envoyé tant que vous ne partagez pas l'image."))
        note.setObjectName("subtitle")
        row = QHBoxLayout()
        copy, save = QPushButton(L("Copier l'image")), QPushButton(L("Enregistrer l'image…"))
        copy.clicked.connect(lambda: [QGuiApplication.clipboard().setImage(self.image), window.toast(L("Image copiée."))])
        save.setObjectName("primary")
        save.clicked.connect(self._save)
        row.addStretch(1)
        row.addWidget(copy)
        row.addWidget(save)
        for widget in (self.view, self.titles, note):
            layout.addWidget(widget)
        layout.addLayout(row)
        self._draw()

    def _draw(self):
        entries = [e for e in (self.window_.engine.library or {}).get("entries") or [] if e.get("exists")]
        songs = sum(1 for e in entries if is_audio(e))
        best = self.space.journal.top(1)
        self.image = draw_card(self.space, len(entries) - songs, songs, best[0][1] if self.titles.isChecked() and best else None)
        self.view.setPixmap(rounded(QPixmap.fromImage(self.image), 480, 480 * self.image.height() // 1080, 20))

    def _save(self):
        path, _ = QFileDialog.getSaveFileName(self, L("Enregistrer l'image…"), "Ma carte Cinevo.png", "PNG (*.png)")
        if path and self.image.save(path, "PNG"):
            self.window_.toast(L("Image enregistrée."))


class SpacePage(QWidget):
    def __init__(self, window):
        super().__init__()
        self.window_, self.engine, self.space = window, window.engine, window.space
        self.setObjectName("page")
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        outer.addWidget(scroll)
        body = QWidget()
        body.setObjectName("page")
        scroll.setWidget(body)
        layout = QVBoxLayout(body)
        layout.setContentsMargins(28, 22, 28, 24)
        layout.setSpacing(16)

        head = QFrame()
        head.setObjectName("hero")
        row = QHBoxLayout(head)
        row.setContentsMargins(24, 22, 24, 22)
        row.setSpacing(20)
        # La photo, le nom, le @pseudo et le niveau se cliquent.
        self.photo = _Clickable(self._photo_menu, L("Modifier la photo de profil"))
        names = QVBoxLayout()
        names.setSpacing(3)
        names.addStretch(1)
        self.name, self.pseudo, self.bio = _Clickable(self._edit, L("Modifier le profil")), _Clickable(self._copy), QLabel()
        self.level = QPushButton()
        self.level.setStyleSheet(f"color:{theme.accent()}; font-weight:700; padding:5px 12px;")
        self.level.setCursor(Qt.CursorShape.PointingHandCursor)
        self.level.clicked.connect(lambda _c=False: scroll.ensureWidgetVisible(self.discover, 0, 400))
        self.level.hide()
        self.name.setStyleSheet("font-size:26px; font-weight:800;")
        self.pseudo.setStyleSheet(f"color:{theme.accent()}; font-weight:600;")
        self.bio.setObjectName("subtitle")
        self.bio.setWordWrap(True)
        for label in (self.name, self.pseudo, self.bio):
            label.setTextFormat(Qt.TextFormat.PlainText)
            names.addWidget(label)
        names.addWidget(self.level, 0, Qt.AlignmentFlag.AlignLeft)
        names.addStretch(1)
        buttons = QVBoxLayout()
        self.friends = QPushButton(L("Compte et amis"))
        self.friends.setObjectName("primary")
        self.friends.clicked.connect(lambda _c=False: self._account())
        buttons.addWidget(self.friends)
        window.account.changed.connect(self._requests)
        for text, action in ((L("Modifier le profil"), self._edit), (L("Ma carte à partager"), self._card), (L("Donner mon avis"), self._feedback)):
            button = QPushButton(text)
            button.clicked.connect(lambda _c=False, a=action: a())
            buttons.addWidget(button)
        row.addWidget(self.photo)
        row.addLayout(names, 1)
        row.addLayout(buttons)
        layout.addWidget(head)

        tiles = QHBoxLayout()
        tiles.setSpacing(12)
        self.tiles = []
        for label in (L("de lecture en tout"), L("ces 7 derniers jours"), L("d'affilée"), L("note moyenne donnée")):
            card, box = self._card_box()
            value, text = QLabel("—"), QLabel(label)
            value.setStyleSheet("font-size:22px; font-weight:800;")
            text.setObjectName("subtitle")
            box.addWidget(value)
            box.addWidget(text)
            tiles.addWidget(card, 1)
            self.tiles.append(value)
        layout.addLayout(tiles)

        middle = QHBoxLayout()
        middle.setSpacing(12)
        card, box = self._card_box(L("Cette semaine"))
        self.bars = _Bars()
        box.addWidget(self.bars)
        middle.addWidget(card, 1)
        self.tops = []
        for title in (L("Vidéos les plus regardées"), L("Morceaux les plus écoutés")):
            card, box = self._card_box(title)
            label = QLabel()
            label.setTextFormat(Qt.TextFormat.PlainText)
            label.setAlignment(Qt.AlignmentFlag.AlignTop)
            label.setWordWrap(True)
            box.addWidget(label, 1)
            middle.addWidget(card, 1)
            self.tops.append(label)
        layout.addLayout(middle)

        heading = QLabel(L("Découvertes"))
        heading.setObjectName("section")
        heading.setStyleSheet("font-size:20px; font-weight:800;")
        line = QHBoxLayout()
        line.addWidget(heading)
        line.addStretch(1)
        ideas = QPushButton("💡   " + L("Idées du moment"))
        ideas.setObjectName("primary")
        ideas.setToolTip(L("Quoi lancer, selon votre temps libre"))
        ideas.clicked.connect(lambda _c=False: IdeasDialog(window).open())
        line.addWidget(ideas)
        channels = QPushButton("📺   " + L("Ma TV"))
        channels.setObjectName("primary")
        channels.setToolTip(L("Vos chaînes, faites avec votre bibliothèque"))
        channels.clicked.connect(lambda _c=False: IdeasDialog(window, tv=True).open())
        line.addWidget(channels)
        club = QPushButton("🏆   " + L("Jeux et tops"))
        club.setObjectName("primary")
        club.setToolTip(L("Hit-parade, quiz, bingo du mois, cassette"))
        club.clicked.connect(lambda _c=False: IdeasDialog(window, club=True).open())
        line.addWidget(club)
        layout.addLayout(line)
        self.progress = 0.0
        self.discover = Discoveries(window, self._level)
        layout.addWidget(self.discover)

        lists = QHBoxLayout()
        lists.setSpacing(12)
        card, box = self._card_box(L("Historique de lecture"), L("Tout effacer"), self._clear)
        self.history = self._list(self._play)
        self.history.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.history.customContextMenuRequested.connect(self._forget)
        box.addWidget(self.history, 1)
        self.keep = QCheckBox(L("Garder l'historique de lecture"))
        self.keep.setChecked(self.space.enabled)
        self.keep.toggled.connect(lambda on: QSettings().setValue("keepHistory", on))
        box.addWidget(self.keep)
        lists.addWidget(card, 1)
        card, box = self._card_box(L("Mes notes et avis"))
        self.reviews = self._list(self._review)
        box.addWidget(self.reviews, 1)
        hint = QLabel(L("Clic droit sur une vidéo de la Bibliothèque › Ma note."))
        hint.setObjectName("subtitle")
        box.addWidget(hint)
        lists.addWidget(card, 1)
        layout.addLayout(lists)
        private = QLabel(L("Sans compte Cinevo Pro, tout reste sur cet appareil. Le Coffre n'apparaît jamais ici."))
        private.setObjectName("subtitle")
        layout.addWidget(private)
        layout.addStretch(1)
        self.space.changed.connect(lambda: self.isVisible() and self.refresh())
        window.thumbnails.loaded.connect(lambda _u: self.isVisible() and self._lists())

    def _card_box(self, title="", button="", action=None):
        card = QFrame()
        card.setObjectName("card")
        box = QVBoxLayout(card)
        box.setContentsMargins(18, 14, 18, 14)
        if title:
            row = QHBoxLayout()
            label = QLabel(title)
            label.setObjectName("section")
            row.addWidget(label)
            row.addStretch(1)
            if button:
                push = QPushButton(button)
                push.clicked.connect(lambda: action())
                row.addWidget(push)
            box.addLayout(row)
        return card, box

    def _list(self, action):
        view = QListWidget()
        view.setIconSize(QSize(80, 45))
        view.setMinimumHeight(330)
        view.setWordWrap(True)
        view.itemClicked.connect(action)
        return view

    def showEvent(self, event):
        super().showEvent(event)
        self.space.save()
        self.refresh()

    def refresh(self):
        data, journal = profile(), self.space.journal
        self.photo.setPixmap(portrait(96, self.progress))
        self.name.setText(data["name"])
        self.pseudo.setText("@" + data["pseudo"])
        self.pseudo.setVisible(bool(data["pseudo"]))
        self.bio.setText(data["bio"] or L("Favoris, historique, notes, statistiques"))
        days = recent_days(366)
        week = [sum(journal.days.get(day, {}).values()) for day in days[:7]]
        stars = [r["stars"] for r in self.space.reviews.values() if r.get("stars")]
        for tile, text in zip(self.tiles, (spent(journal.video + journal.audio), spent(sum(week)), L("{n} jour(s)", n=journal.streak(days)),
                                           QLocale(i18n.code()).toString(sum(stars) / len(stars), "f", 1) + "/5" if stars else "—")):
            tile.setText(text)
        locale = QLocale(i18n.code())
        self.bars.values = week[::-1]
        self.bars.names = [locale.dayName(datetime.date.fromisoformat(day).isoweekday(), QLocale.FormatType.ShortFormat) for day in days[:7]][::-1]
        self.bars.update()
        for label, video in zip(self.tops, (True, False)):
            label.setText("\n".join(f"{k + 1}.  {title[:48]}  ·  {spent(seconds)}" for k, (_p, title, seconds) in enumerate(journal.top(5, video)))
                          or L("Rien pour l'instant"))
        self._lists()
        self.discover.refresh()

    def _icon(self, entry, video):
        pixmap = self.window_.thumbnails.for_entry(entry) if entry else None
        return QIcon(rounded(pixmap, 80, 45, 6) if pixmap else placeholder(80, 45, not video))

    def _lists(self):
        entries = {e.get("filepath"): e for e in (self.engine.library or {}).get("entries") or []}
        position = self.history.verticalScrollBar().value()
        self.history.clear()
        locale = QLocale(i18n.code())
        for event in [e for e in self.space.journal.events if e["seconds"] >= 8][:150]:
            when = datetime.datetime.fromtimestamp(event["start"])
            text = f'{event["title"]}\n{locale.toString(when.date(), "ddd d MMM")} · {when:%H:%M} · {spent(event["seconds"])}'
            item = QListWidgetItem(self._icon(entries.get(event["path"]), event["video"]), text)
            item.setData(Qt.ItemDataRole.UserRole, event)
            self.history.addItem(item)
        self.history.verticalScrollBar().setValue(position)
        self.reviews.clear()
        for path, review in sorted(self.space.reviews.items(), key=lambda pair: -pair[1].get("date", 0)):
            stars = "★" * review.get("stars", 0)
            item = QListWidgetItem(self._icon(entries.get(path), not is_audio(entries.get(path) or {})), "\n".join(p for p in (review.get("title", ""), stars, review.get("text", "")[:160]) if p))
            item.setData(Qt.ItemDataRole.UserRole, (path, review.get("title", "")))
            self.reviews.addItem(item)

    # -- actions

    def _play(self, item):
        path = item.data(Qt.ItemDataRole.UserRole)["path"]
        if os.path.exists(path):
            self.window_.play_path(path)
        else:
            self.window_.toast(L("Ce fichier n'est plus dans la bibliothèque."))

    def _forget(self, point):
        item = self.history.itemAt(point)
        if item:
            from PySide6.QtWidgets import QMenu
            menu = QMenu(self)
            menu.addAction(L("Supprimer")).triggered.connect(lambda: self.space.forget(item.data(Qt.ItemDataRole.UserRole)))
            menu.exec(self.history.viewport().mapToGlobal(point))

    def _clear(self):
        if QMessageBox.question(self, L("Tout effacer"), L("Effacer tout l'historique et les statistiques ?")) == QMessageBox.StandardButton.Yes:
            self.space.clear()

    def _review(self, item):
        path, title = item.data(Qt.ItemDataRole.UserRole)
        ReviewDialog(self, self.space, path, title).exec()

    def _edit(self):
        if ProfileDialog(self).exec():
            self.refresh()

    def _level(self, head):
        self.progress = max(.02, float(head["value"]))
        self.photo.setPixmap(portrait(96, self.progress))
        self.level.setText(f'★  {head["name"]} · {head["rank"]}')
        self.level.show()

    def _copy(self):
        QGuiApplication.clipboard().setText(self.pseudo.text())
        self.window_.toast(L("Nom d'utilisateur copié."))

    def _photo_menu(self):
        from PySide6.QtWidgets import QMenu
        menu, path = QMenu(self), profile()["photo"]
        if path:
            menu.addAction(L("Agrandir la photo")).triggered.connect(lambda: self._enlarge(path))
        menu.addAction(L("Choisir une photo")).triggered.connect(lambda: pick_photo(self) and self.refresh())
        if path:
            menu.addAction(L("Retirer la photo de profil")).triggered.connect(lambda: [keep_photo(""), self.refresh()])
        menu.exec(self.photo.mapToGlobal(self.photo.rect().bottomLeft()))

    def _enlarge(self, path):
        box = QDialog(self)
        box.setWindowTitle(profile()["name"])
        layout = QVBoxLayout(box)
        layout.setContentsMargins(0, 0, 0, 0)
        big = _Clickable(box.accept)
        big.setPixmap(QPixmap(path).scaled(600, 600, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        layout.addWidget(big)
        box.open()

    def _card(self):
        CardDialog(self.window_, self.space).exec()

    def _account(self):
        from .account import AccountDialog
        AccountDialog(self.window_, self.window_.account).exec()
        self.refresh()

    def _requests(self):
        waiting = self.window_.account.requests
        self.friends.setText(L("Compte et amis") + (f" ({waiting})" if waiting else ""))

    def _feedback(self):
        FeedbackDialog(self, self.window_.version).exec()
