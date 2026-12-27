"""Fenêtre « Cinevo Pro » : compte facultatif, amis et leurs avis (mêmes écrans que sur iPhone et Android)."""

import base64
import datetime

from PySide6.QtCore import QSettings, Qt, QTimer
from PySide6.QtGui import QColor, QImage, QPainter, QPixmap
from PySide6.QtWidgets import (QApplication, QCheckBox, QDialog, QFrame, QHBoxLayout, QLabel, QLineEdit, QListWidget, QListWidgetItem, QMenu, QMessageBox, QPlainTextEdit,
                               QPushButton, QScrollArea, QTabWidget, QVBoxLayout, QWidget)

from .. import theme
from ..account import avatar
from ..i18n import L
from ..util import rounded
from .space import profile, spent


def _photo(person, side=44):
    image = QImage.fromData(base64.b64decode(person.get("avatar") or ""))
    if image.isNull():
        picture = QPixmap(side, side)
        picture.fill(QColor(theme.accent()))
        painter = QPainter(picture)
        painter.setPen(QColor("white"))
        painter.drawText(picture.rect(), Qt.AlignmentFlag.AlignCenter, (person.get("name") or "?")[:1].upper())
        painter.end()
    else:
        picture = QPixmap.fromImage(image)
    label = QLabel()
    label.setPixmap(rounded(picture, side, side, side / 2))
    label.setFixedSize(side, side)
    return label


def _text(text, style="", muted=False):
    label = QLabel(text)
    label.setTextFormat(Qt.TextFormat.PlainText)      # un nom ou un avis ne peut pas glisser de code
    label.setWordWrap(True)
    label.setStyleSheet(style)
    if muted:
        label.setObjectName("subtitle")
    return label


def _button(text, action, primary=False):
    button = QPushButton(text)
    if primary:
        button.setObjectName("primary")
    button.clicked.connect(lambda _checked=False: action())
    return button


class _Week(QWidget):
    """Les sept derniers jours, aujourd'hui à droite."""

    def __init__(self, days):
        super().__init__()
        self.days = [float(d or 0) for d in days]
        self.setFixedHeight(64)
        self.setToolTip(L("7 derniers jours"))

    def paintEvent(self, _event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setPen(Qt.PenStyle.NoPen)
        most, count = max(1.0, *self.days), max(1, len(self.days))
        wide = self.width() / count
        for index, seconds in enumerate(self.days):
            color = QColor(theme.accent())
            color.setAlphaF(1.0 if index == count - 1 else 0.4)
            painter.setBrush(color)
            tall = max(4, 60 * seconds / most)
            painter.drawRoundedRect(int(index * wide + 4), int(62 - tall), int(wide - 8), int(tall), 4, 4)
        painter.end()


def _top_row(window, rank, item, detail, leave=None):
    """Un titre classé ; « Chercher » le cherche en ligne pour l'ajouter chez soi."""
    line = QWidget()
    row = QHBoxLayout(line)
    row.setContentsMargins(0, 2, 0, 2)
    number = _text(str(rank), f"font-size:19px; font-weight:800; color:{theme.accent() if rank == 1 else 'gray'};")
    number.setFixedWidth(28)
    row.addWidget(number)
    names = QVBoxLayout()
    names.setSpacing(1)
    names.addWidget(_text(item.get("title") or "", "font-weight:600;"))
    names.addWidget(_text(detail, "font-size:12px;", True))
    row.addLayout(names, 1)

    def find():
        if leave:
            leave()
        window.open_page("download")
        window.download.search_for(item.get("title") or "")
    row.addWidget(_button(L("Chercher"), find))
    return line


class FriendDialog(QDialog):
    """La page d'un ami : goûts en commun, activité de la semaine, titres préférés."""

    def __init__(self, parent, window, account, person):
        super().__init__(parent)
        self.window_, self.parent_ = window, parent
        self.setWindowTitle(person.get("name") or "")
        self.resize(480, 640)
        layout = QVBoxLayout(self)
        self.area = QScrollArea()
        self.area.setWidgetResizable(True)
        self.area.setFrameShape(QFrame.Shape.NoFrame)
        self.area.setWidget(_text(L("Chargement…"), muted=True))
        layout.addWidget(self.area)
        account.call("friend", self._show, id=person["id"])

    def _leave(self):
        self.accept()
        self.parent_.accept()

    def _show(self, taste, error):
        body = QWidget()
        box = QVBoxLayout(body)
        self.area.setWidget(body)
        if error:
            box.addWidget(_text(error, "color:#F59E0B;"))
            return
        head = QHBoxLayout()
        head.addWidget(_photo(taste, 84))
        names = QVBoxLayout()
        names.addWidget(_text(taste.get("name") or "", "font-size:20px; font-weight:800;"))
        names.addWidget(_text("@" + (taste.get("handle") or ""), muted=True))
        if taste.get("bio"):
            names.addWidget(_text(taste["bio"]))
        if taste.get("match") is not None:
            names.addWidget(_text(L("{n} % de goûts en commun", n=int(taste["match"])), f"color:{theme.accent()}; font-weight:700;"))
        if taste.get("since"):
            names.addWidget(_text(L("Amis depuis le {date}", date=datetime.datetime.fromtimestamp(taste["since"]).strftime("%d/%m/%Y")), "font-size:12px;", True))
        head.addLayout(names, 1)
        box.addLayout(head)
        songs, videos = taste.get("songs") or [], taste.get("videos") or []
        if not taste.get("share"):
            box.addWidget(_text(L("{name} ne montre pas encore ses tops. Cela s'active dans Cinevo Pro, onglet Compte.", name=taste.get("name")), muted=True))
        elif not songs and not videos:
            box.addWidget(_text(L("Rien d'écouté ces 30 derniers jours."), muted=True))
        else:
            title = "font-size:16px; font-weight:700; margin-top:10px;"
            box.addWidget(_text(L("30 derniers jours"), title))
            sums = [f"{name} : {spent(float(taste.get(key) or 0))}" for key, name in (("audio", L("Musique")), ("video_seconds", L("Vidéos"))) if taste.get(key)]
            box.addWidget(_text("     ".join(sums), muted=True))
            box.addWidget(_Week(taste.get("days") or [0] * 7))
            if taste.get("common"):
                box.addWidget(_text(L("Vous aimez tous les deux"), title))
                box.addWidget(_text("\n".join("♥  " + t for t in taste["common"]), f"color:{theme.accent()};"))
            for name, items in ((L("Les plus écoutés"), songs), (L("Les plus regardés"), videos)):
                if items:
                    box.addWidget(_text(name, title))
                for rank, item in enumerate(items, 1):
                    detail = spent(float(item.get("seconds") or 0)) + " · " + L("{n} fois", n=int(item.get("plays") or 1))
                    box.addWidget(_top_row(self.window_, rank, item, detail, self._leave))
        box.addStretch(1)


REACTIONS = (("love", "❤️"), ("fire", "🔥"), ("clap", "👏"), ("laugh", "😂"), ("wow", "😮"))
MOODS = ("🎧", "😍", "🔥", "🎬", "🕺", "😴", "😢", "💪")


class AdviseDialog(QDialog):
    """« Conseiller un titre » : choisi dans ce qu'on a lu récemment, avec un petit mot."""

    def __init__(self, parent, window, account, person):
        super().__init__(parent)
        self.setWindowTitle(L("Conseiller un titre"))
        self.resize(420, 520)
        layout = QVBoxLayout(self)
        note, error, titles = QLineEdit(), _text("", "color:#F59E0B;"), QListWidget()
        note.setMaxLength(140)
        note.setPlaceholderText(L("Un petit mot (facultatif)"))
        seen = {}
        for event in window.space.journal.events:
            if event["seconds"] >= 8:
                seen.setdefault(event["title"], bool(event["video"]))
        for title, video in list(seen.items())[:60]:
            item = QListWidgetItem(("▶   " if video else "♫   ") + title)
            item.setData(Qt.ItemDataRole.UserRole, (title, video))
            titles.addItem(item)

        def done(message):
            error.setText(message or "")
            if not message:
                window.toast(L("Titre conseillé."))
                self.accept()

        def send(item):
            title, video = item.data(Qt.ItemDataRole.UserRole)
            account.exchange("suggest", done, id=person["id"], title=title, video=video, note=note.text())
        titles.itemClicked.connect(send)
        for widget in (note, error, titles):
            layout.addWidget(widget)


class PollDialog(QDialog):
    """« On regarde quoi ce soir ? » : une question et deux à quatre titres."""

    def __init__(self, parent, account):
        super().__init__(parent)
        self.setWindowTitle(L("Nouveau sondage"))
        self.resize(420, 330)
        layout = QVBoxLayout(self)
        question, error = QLineEdit(L("On regarde quoi ce soir ?")), _text("", "color:#F59E0B;")
        question.setMaxLength(120)
        layout.addWidget(question)
        choices = []
        for number in range(1, 5):
            field = QLineEdit()
            field.setMaxLength(80)
            field.setPlaceholderText(L("Choix {n}", n=number))
            if number <= len(account.later()):
                field.setText(account.later()[number - 1][:80])
            choices.append(field)
            layout.addWidget(field)

        def done(message):
            error.setText(message or "")
            if not message:
                self.accept()

        def send():
            options = [field.text().strip() for field in choices if field.text().strip()]
            if len(options) < 2 or not question.text().strip():
                error.setText(L("Écrivez une question et au moins deux choix."))
                return
            account.exchange("poll", done, question=question.text(), options=options)
        layout.addWidget(error)
        layout.addWidget(_text(L("Vos amis votent pendant une semaine. Ils voient les totaux, pas les noms."), "font-size:12px;", True))
        layout.addWidget(_button(L("Envoyer"), send, True))


class ReviewDialog(QDialog):
    """Changer les étoiles ou le texte d'un avis déjà partagé."""

    def __init__(self, parent, account, post, done):
        super().__init__(parent)
        self.setWindowTitle(L("Modifier mon avis"))
        self.resize(420, 300)
        layout, row = QVBoxLayout(self), QHBoxLayout()
        self.stars, self.buttons = int(post.get("stars") or 0), []
        words, error = QPlainTextEdit(post.get("text") or ""), _text("", "color:#F59E0B;")
        layout.addWidget(_text(post.get("title") or "", "font-size:16px; font-weight:700;"))
        for value in range(1, 6):
            button = _button("", lambda v=value: self._rate(v))
            button.setFlat(True)
            self.buttons.append(button)
            row.addWidget(button)
        row.addStretch(1)
        layout.addLayout(row)
        layout.addWidget(words)
        layout.addWidget(error)

        def finish(_result, message):
            error.setText(message or "")
            if not message:
                self.accept()
                done(None)
        layout.addWidget(_button(L("Enregistrer"), lambda: account.call(
            "post", finish, kind="review", title=post.get("title"), video=bool(post.get("video")), stars=self.stars,
            text=words.toPlainText().strip()[:500]), True))
        self._rate(self.stars)

    def _rate(self, value):
        self.stars = value
        for number, button in enumerate(self.buttons, 1):
            button.setText("★" if number <= value else "☆")
            button.setStyleSheet(f"font-size:26px; border:none; background:transparent; color:{theme.accent()};")


class AccountDialog(QDialog):
    def __init__(self, window, account):
        super().__init__(window)
        self.account, self.window_ = account, window
        self.creating, self.view, self.tab = False, None, 0
        self.found, self.notice = None, ""
        self.show_only, self.opened, self.drafts, self.news = "all", set(), {}, []
        self.setWindowTitle("Cinevo Pro")
        self.resize(560, 700)
        self.outer = QVBoxLayout(self)
        self.outer.setContentsMargins(18, 16, 18, 16)
        self.error = _text("", "color:#F59E0B; font-weight:600;")
        self.error.hide()
        self.outer.addWidget(self.error)
        self.body = None
        account.changed.connect(self.render)
        self.finished.connect(lambda _code: account.changed.disconnect(self.render))
        self.render()
        account.restore(self._restored)

    def _restored(self, error):
        self._report(error)
        if self.account.profile:
            self.account.load(self._report)

    def _report(self, error):
        self.error.setText(error or "")
        self.error.setVisible(bool(error))

    def _act(self, action, **values):
        def done(_result, error):
            self._report(error)
            if not error:
                self.account.load(self._report)
                if self.found is not None:
                    self._search()
        self.account.call(action, done, **values)

    # -- affichage --------------------------------------------------------

    def render(self):
        account = self.account
        view = "login" if not account.signed else "tabs" if account.profile else "profile" if account.loaded else "wait"
        # Un formulaire en cours de saisie n'est jamais effacé par une réponse du serveur.
        if view == self.view and view in ("login", "profile", "wait"):
            return
        if view == "tabs" and self.view == "tabs":
            self._fill()
            return
        self.view = view
        if self.body:
            self.outer.removeWidget(self.body)
            self.body.hide()
            self.body.deleteLater()
        self.body = QWidget()
        self.outer.addWidget(self.body, 1)
        box = QVBoxLayout(self.body)
        box.setContentsMargins(0, 0, 0, 0)
        box.setSpacing(10)
        if view == "login":
            self._login(box)
        elif view == "profile":
            self._profile(box)
            box.addStretch(1)
        elif view == "wait":
            box.addStretch(1)
            box.addWidget(_text("…", "font-size:28px;"), 0, Qt.AlignmentFlag.AlignCenter)
            box.addWidget(_button(L("Réessayer"), lambda: account.restore(self._restored)))
            box.addWidget(_button(L("Se déconnecter"), lambda: account.call("logout")))
            box.addStretch(1)
        else:
            self.tabs = QTabWidget()
            self.lists = []
            for title in (L("Fil"), L("Amis")):
                scroll = QScrollArea()
                scroll.setWidgetResizable(True)
                scroll.setFrameShape(QFrame.Shape.NoFrame)
                self.tabs.addTab(scroll, title)
                self.lists.append(scroll)
            settings = QWidget()
            inner = QVBoxLayout(settings)
            self._profile(inner)
            inner.addWidget(_text(L("Sécurité"), "font-size:18px; font-weight:700; margin-top:8px;"))
            inner.addWidget(_text(account.email, muted=True))
            self.current, self.renew, self.address = QLineEdit(), QLineEdit(), QLineEdit()
            for field, hint in ((self.current, L("Mot de passe actuel")), (self.renew, L("Nouveau mot de passe"))):
                field.setPlaceholderText(hint)
                field.setEchoMode(QLineEdit.EchoMode.Password)
            self.address.setPlaceholderText(L("Nouvel e-mail"))
            self.changed = _text("", f"color:{theme.accent()}; font-weight:600;")
            for widget in (self.current, self.renew,
                           _button(L("Changer le mot de passe"), lambda: self._change("password", L("Mot de passe changé."), password=self.renew.text())), self.address,
                           _button(L("Changer l'e-mail"), lambda: self._change("change_email", L("Touchez le lien envoyé à la nouvelle adresse pour confirmer (et celui de l'ancienne si vous en recevez un)."), email=self.address.text())),
                           self.changed, _button(L("Se déconnecter de tous les appareils"), lambda: account.call("logout", everywhere=True))):
                inner.addWidget(widget)
            row = QHBoxLayout()
            row.addWidget(_button(L("Se déconnecter"), lambda: account.call("logout")))
            row.addWidget(_button(L("Supprimer mon compte"), self._delete))
            inner.addLayout(row)
            inner.addWidget(_text(L("Vos vidéos, favoris et réglages restent sur l'appareil. Si vous utilisez aussi TransferBox, votre accès à TransferBox est gardé."), muted=True))
            inner.addStretch(1)
            scroll = QScrollArea()
            scroll.setWidgetResizable(True)
            scroll.setFrameShape(QFrame.Shape.NoFrame)
            scroll.setWidget(settings)
            self.tabs.addTab(scroll, L("Compte"))
            box.addWidget(self.tabs)
            self.query = ""
            self._fill()

    def _login(self, box):
        box.addWidget(_text(L("Vos amis dans Cinevo"), "font-size:22px; font-weight:800;"))
        box.addWidget(_text(L("Retrouvez vos amis et partagez vos avis. C'est facultatif : sans compte, Cinevo marche exactement pareil."), muted=True))
        self.email, self.password = QLineEdit(), QLineEdit()
        self.email.setPlaceholderText(L("E-mail ou nom d'utilisateur"))
        self.password.setPlaceholderText(L("Mot de passe"))
        self.password.setEchoMode(QLineEdit.EchoMode.Password)
        self.password.returnPressed.connect(self._send)
        self.agreed = QCheckBox()
        agree = _text(L("J'ai au moins 13 ans et j'accepte que mon profil soit visible par les autres membres."))
        self.agree_row = QWidget()
        row = QHBoxLayout(self.agree_row)
        row.setContentsMargins(0, 0, 0, 0)
        row.addWidget(self.agreed)
        row.addWidget(agree, 1)
        self.send = _button("", self._send, True)
        self.other = _button("", self._switch)
        self.forgot = _button(L("Mot de passe oublié"), self._forgot)
        self.info = _text("", f"color:{theme.accent()}; font-weight:600;")
        # Après une inscription ou un mot de passe oublié : le lien reçu par e-mail se colle ici.
        self.step, self.proof, self.fresh = "", QLineEdit(), QLineEdit()
        self.proof.setPlaceholderText(L("Lien ou code reçu par e-mail"))
        self.fresh.setPlaceholderText(L("Nouveau mot de passe"))
        self.fresh.setEchoMode(QLineEdit.EchoMode.Password)
        self.prove = _button("", self._prove, True)
        self.resend = _button(L("Renvoyer l'e-mail"), self._resend)
        self.waiting = QWidget()
        column = QVBoxLayout(self.waiting)
        column.setContentsMargins(0, 0, 0, 0)
        for widget in (self.proof, self.fresh, _text(L("Le plus simple : gardez le doigt sur le lien de l'e-mail, copiez-le sans l'ouvrir, puis collez-le ici. Il ne sert qu'une fois."), muted=True), self.prove, self.resend):
            column.addWidget(widget)
        self.waiting.hide()
        for widget in (self.email, self.password, self.agree_row, self.send, self.info, self.waiting, self.other, self.forgot):
            box.addWidget(widget)
        box.addWidget(_text(L("Les comptes sont communs avec TransferBox, un autre service de Faxel : le même e-mail et le même mot de passe ouvrent les deux, et les e-mails reçus portent son nom."), muted=True))
        box.addStretch(1)
        self._mode()

    def _mode(self):
        self.agree_row.setVisible(self.creating)
        self.forgot.setVisible(not self.creating)
        self.email.setPlaceholderText(L("E-mail") if self.creating else L("E-mail ou nom d'utilisateur"))
        self.send.setText(L("Créer un compte") if self.creating else L("Se connecter"))
        self.other.setText(L("J'ai déjà un compte") if self.creating else L("Créer un compte"))

    def _wait(self, step):
        self.step = step
        self.fresh.setVisible(step == "reset")
        self.resend.setVisible(step == "confirm")
        self.prove.setText(L("Changer le mot de passe") if step == "reset" else L("Confirmer mon e-mail"))
        self.waiting.show()

    def _prove(self):
        def done(_result, error):
            self._report(error)
            if self.view == "login":
                self.proof.clear()
            if not error:
                self.account.restored = True
                self._restored(None)
        self.account.call(self.step, done, email=self.email.text(), proof=self.proof.text(), password=self.fresh.text())

    def _resend(self):
        def done(_result, error):
            self._report(error)
            if not error and self.view == "login":
                self.info.setText(L("E-mail renvoyé."))
        self.account.call("resend", done, email=self.email.text())

    def _switch(self):
        self.creating = not self.creating
        self._report(None)
        self.info.setText("")
        self._mode()

    def _send(self):
        self.send.setEnabled(False)
        self.info.setText("")

        def done(result, error):
            if self.view == "login":
                self.send.setEnabled(True)
            self._report(error)
            if error:
                return
            if self.view == "login":
                self.password.clear()
            if result.get("confirm"):
                self.creating = False
                self._mode()
                self._wait("confirm")
                self.info.setText(L("Un e-mail est parti à {email}. Touchez son lien pour confirmer, puis revenez vous connecter ici.", email=result["confirm"]))
            else:
                self.account.restored = True
                self._restored(None)
        self.account.call("signup" if self.creating else "login", done, email=self.email.text(), password=self.password.text(),
                          agreed=self.agreed.isChecked())

    def _forgot(self):
        def done(_result, error):
            self._report(error)
            if not error and self.view == "login":
                self._wait("reset")
                self.info.setText(L("Si un compte existe, un e-mail vient de partir pour changer le mot de passe."))
        self.account.call("recover", done, email=self.email.text())

    def _profile(self, box):
        known, local = self.account.profile or {}, profile()
        self.handle, self.name = QLineEdit(known.get("handle") or local["pseudo"]), QLineEdit(known.get("name") or local["name"])
        self.bio = QPlainTextEdit(known["bio"] if known else local["bio"])
        self.handle.setMaxLength(24)
        self.name.setMaxLength(40)
        self.bio.setFixedHeight(70)
        self.share = QCheckBox(L("Partager automatiquement ce que je regarde et écoute"))
        self.share.setChecked(bool(known.get("share_activity")))
        box.addWidget(_text(L("Votre profil public"), "font-size:18px; font-weight:700;"))
        for title, widget in ((L("Nom d'utilisateur"), self.handle), (L("Nom du profil"), self.name), (L("Bio"), self.bio)):
            box.addWidget(_text(title, muted=True))
            box.addWidget(widget)
        box.addWidget(_text(L("Vos amis vous cherchent par votre nom d'utilisateur. La photo est celle de « Modifier le profil »."), muted=True))
        box.addWidget(self.share)
        box.addWidget(_text(L("Seulement avec vos amis, et seulement les titres. Jamais le Coffre, les fichiers ni les liens."), muted=True))
        self.save = _button(L("Enregistrer") if known else L("Créer mon profil"), self._save, True)
        box.addWidget(self.save)

    def _save(self):
        first, save = not self.account.profile, self.save
        save.setEnabled(False)
        if self.share.isChecked() and not (self.account.profile or {}).get("share_activity"):
            self.account.start_sharing()

        def done(_result, error):
            if self.save is save:
                save.setEnabled(True)
            self._report(error)
            if error:
                return
            QSettings().setValue("profile/pseudo", self.account.profile["handle"])
            save.setText(L("Enregistré"))
            if first:
                self.account.load(self._report)
        self.account.call("save_profile", done, handle=self.handle.text(), name=self.name.text(), bio=self.bio.toPlainText().strip()[:160],
                          share_activity=self.share.isChecked(), avatar=avatar(profile()["photo"]))

    def _change(self, action, success, **values):
        def done(_result, error):
            self._report(error)
            if self.view == "tabs":
                self.changed.setText("" if error else success)
                if not error:
                    for field in (self.current, self.renew, self.address):
                        field.clear()
        self.account.call(action, done, current=self.current.text(), **values)

    def _delete(self):
        question = L("Supprimer le compte et tout ce que vous avez partagé ? C'est définitif.")
        if QMessageBox.question(self, "Cinevo Pro", question) == QMessageBox.StandardButton.Yes:
            self.account.call("delete", lambda _r, error: self._report(error))

    # -- fil et amis ------------------------------------------------------

    def _fill(self):
        # Un message en cours d'écriture n'est jamais effacé par une réponse du serveur.
        writing = QApplication.focusWidget()
        if isinstance(writing, QLineEdit) and writing.property("reply") and writing.text():
            self.drafts[writing.property("reply")] = writing.text()
        writing = writing.property("reply") if isinstance(writing, QLineEdit) else None
        place = self.lists[0].verticalScrollBar().value()
        requests = self.account.requests
        self.tabs.setTabText(1, L("Amis") + (f" ({requests})" if requests else ""))
        feed = QWidget()
        box = QVBoxLayout(feed)
        self._social(box)
        if self.account.week_top:
            card = QFrame()
            card.setObjectName("card")
            tops = QVBoxLayout(card)
            tops.addWidget(_text(L("Top de la semaine"), "font-size:16px; font-weight:700;"))
            for rank, item in enumerate(self.account.week_top[:5], 1):
                tops.addWidget(_top_row(self.window_, rank, item, ", ".join(item.get("names") or []), self.accept))
            box.addWidget(card)
        box.addWidget(self._consent())
        if not self.account.posts:
            box.addWidget(_text(L("Les avis de vos amis apparaîtront ici. Pour partager le vôtre : « Ma note », puis « Partager avec mes amis »."), muted=True))
        else:
            row = QHBoxLayout()
            for key, name in (("all", L("Tout")), ("review", L("Avis")), ("activity", L("Activité")), ("mine", L("Moi"))):
                button = _button(name, lambda k=key: self._only(k))
                button.setCheckable(True)
                button.setChecked(self.show_only == key)
                button.setStyleSheet(theme.toggle() + "QPushButton{padding:5px 14px; border-radius:11px;}")
                row.addWidget(button)
            row.addStretch(1)
            box.addLayout(row)
        shown = [post for post in self.account.posts if self.show_only == "all" or (self.show_only == "mine" and post.get("mine"))
                 or self.show_only == ("activity" if post.get("kind") == "activity" else "review")]
        for post in shown:
            box.addWidget(self._post(post))
        box.addStretch(1)
        self.lists[0].setWidget(feed)
        QTimer.singleShot(0, lambda: self.lists[0].verticalScrollBar().setValue(place) if self.view == "tabs" else None)
        if writing:
            for field in feed.findChildren(QLineEdit):
                if field.property("reply") == writing:
                    field.setFocus()

        # La recherche garde ce qui est écrit, et le curseur.
        typing = hasattr(self, "field") and self.field.hasFocus() if self.lists[1].widget() else False
        friends = QWidget()
        box = QVBoxLayout(friends)
        row = QHBoxLayout()
        self.field = QLineEdit(self.query)
        self.field.setPlaceholderText(L("Chercher un @pseudo"))
        self.field.textChanged.connect(lambda text: setattr(self, "query", text))
        self.field.returnPressed.connect(self._search)
        row.addWidget(self.field, 1)
        row.addWidget(_button(L("Chercher"), self._search, True))
        box.addLayout(row)
        for person in self.found or []:
            link = person.get("link")
            if link == "friend":
                side = [_text(L("Amis"), muted=True)]
            elif link == "asked":
                side = [_text(L("Demande envoyée"), muted=True)]
            else:
                side = [_button(L("Accepter") if link == "asks" else L("Ajouter"), lambda p=person: self._act("ask", id=p["id"]), True)]
            box.addWidget(self._person(person, side))
        if self.found == []:
            box.addWidget(_text(L("Personne n'a ce nom d'utilisateur."), muted=True))
        people = self.account.people
        for key, title in (("incoming", L("Demandes reçues")), ("friends", L("Mes amis")), ("outgoing", L("Demandes envoyées")), ("blocked", L("Personnes bloquées"))):
            if not people[key] and key != "friends":
                continue
            box.addWidget(_text(title, "font-weight:700; margin-top:8px;"))
            if not people[key]:
                box.addWidget(_text(L("Cherchez une personne par son nom d'utilisateur pour l'ajouter."), muted=True))
            for person in people[key]:
                on = lambda action, p=person: (lambda: self._act(action, id=p["id"]))  # noqa: E731
                side = {"incoming": lambda: [_button(L("Refuser"), on("remove")), _button(L("Accepter"), on("accept"), True)],
                        "friends": lambda: [self._more((L("Retirer"), on("remove")), (L("Signaler"), on("report")), (L("Bloquer"), on("block")))],
                        "outgoing": lambda: [_button(L("Annuler"), on("remove"))],
                        "blocked": lambda: [_button(L("Débloquer"), on("unblock"))]}[key]()
                box.addWidget(self._person(person, side))
        box.addStretch(1)
        self.lists[1].setWidget(friends)
        if typing:
            self.field.setFocus()

    def _reactions(self, box, post):
        if not self.account.social:
            return
        known = (self.account.social.get("reactions") or {}).get(str(post["id"])) or {}
        row = QHBoxLayout()
        for kind, emoji in REACTIONS:
            count, mine = int((known.get("counts") or {}).get(kind) or 0), known.get("mine") == kind
            button = _button(f"{emoji} {count}" if count else emoji,
                             lambda k=kind, m=mine: self.account.exchange("react", self._report, item=str(post["id"]), kind="" if m else k))
            button.setCheckable(True)
            button.setChecked(mine)
            button.setStyleSheet(theme.toggle() + "QPushButton{padding:3px 9px;}")
            row.addWidget(button)
        row.addStretch(1)
        box.addLayout(row)

    def _only(self, key):
        self.show_only = key
        self._fill()

    def _find(self, title):
        self.accept()
        self.window_.open_page("download")
        self.window_.download.search_for(title)

    def _replies(self, box, post):
        """Les réponses à un avis, et de quoi répondre."""
        ident = str(post["id"])
        replies = (self.account.social.get("comments") or {}).get(ident) or []
        for reply in replies if ident in self.opened else replies[-2:]:
            line = QHBoxLayout()
            line.addWidget(_text(f'{L("Vous") if reply.get("mine") else reply["author"]["name"]} : {reply.get("text")}', "font-size:13px;"), 1)
            if reply.get("can_delete"):
                erase = _button("✕", lambda i=reply["id"]: self.account.exchange("uncomment", self._report, item=str(i)))
                erase.setFixedSize(26, 26)
                erase.setStyleSheet("padding:0; border:none; background:transparent;")
                line.addWidget(erase)
            box.addLayout(line)
        if len(replies) > 2 and ident not in self.opened:
            box.addWidget(_button(L("Voir les {n} réponses", n=len(replies)), lambda: (self.opened.add(ident), self._fill())), 0, Qt.AlignmentFlag.AlignLeft)
        field = QLineEdit(self.drafts.get(ident, ""))
        field.setMaxLength(300)
        field.setProperty("reply", ident)
        field.setPlaceholderText(L("Répondre…"))
        field.textChanged.connect(lambda text: self.drafts.__setitem__(ident, text))

        def send():
            text = field.text().strip()
            if text:
                self.drafts.pop(ident, None)
                self.opened.add(ident)
                field.blockSignals(True)
                field.clear()
                self.account.exchange("comment", lambda error: (self._report(error), error and self.drafts.__setitem__(ident, text)), item=ident, text=text)
        field.returnPressed.connect(send)
        box.addWidget(field)

    def _later(self, box):
        titles = self.account.later()
        if not titles:
            return
        card = QFrame()
        card.setObjectName("card")
        inner = QVBoxLayout(card)
        inner.addWidget(_text(L("À découvrir"), "font-size:16px; font-weight:700;"))
        for title in titles[:8]:
            line = QHBoxLayout()
            line.addWidget(_text(title), 1)
            line.addWidget(_button(L("Chercher"), lambda t=title: self._find(t)))
            line.addWidget(_button("✓", lambda t=title: self.account.keep(t, False)))
            inner.addLayout(line)
        box.addWidget(card)

    def _poll(self, poll):
        card = QFrame()
        card.setObjectName("card")
        inner, head = QVBoxLayout(card), QHBoxLayout()
        head.addWidget(_photo(poll["author"], 34))
        head.addWidget(_text(poll.get("question") or "", "font-size:15px; font-weight:700;"), 1)
        if poll.get("mine"):
            head.addWidget(self._more((L("Supprimer"), lambda: self.account.exchange("unpoll", self._report, item=str(poll["id"])))))
        inner.addLayout(head)
        counts, chosen = [int(c or 0) for c in poll.get("counts") or []], poll.get("choice")
        total = sum(counts)
        for k, option in enumerate(poll.get("options") or []):
            count = counts[k] if k < len(counts) else 0
            part = round(100 * count / total) if total else 0
            words = f'{"✓  " if chosen == k else ""}{option}' + (f"     {part} %" if chosen is not None else "")
            button = _button(words, lambda c=k: self.account.exchange("vote", self._report, item=str(poll["id"]), choice=c))
            shade = QColor(theme.accent())
            wash = f"rgba({shade.red()},{shade.green()},{shade.blue()},70)"
            edge = part / 100 if chosen is not None else 0
            button.setStyleSheet("QPushButton { text-align:left; padding:9px 14px; border-radius:10px;" + (
                f" background:qlineargradient(x1:0,y1:0,x2:1,y2:0, stop:0 {wash}, stop:{max(0, edge - .001):.3f} {wash}, stop:{edge:.3f} rgba(127,127,127,30), stop:1 rgba(127,127,127,30));"
                if 0 < edge < 1 else f" background:{wash if edge else 'rgba(127,127,127,30)'};") + " }")
            inner.addWidget(button)
        inner.addWidget(_text(L("{n} vote(s)", n=total), "font-size:12px;", True))
        return card

    def _social(self, box):
        """Nouvelles, sondages, humeur, conseils reçus et classement, en haut du fil."""
        self._later(box)
        social = self.account.social
        if not social:
            return
        fresh = self.account.fresh_news()
        if fresh:
            self.news = fresh
            self.account.news_read()
        if self.news:
            card = QFrame()
            card.setObjectName("card")
            inner = QVBoxLayout(card)
            inner.addWidget(_text(L("Du nouveau sur vos avis"), "font-size:16px; font-weight:700;"))
            emojis = dict(REACTIONS)
            for item in self.news[:6]:
                did = L("{name} a répondu : {text}", name=item["name"], text=item.get("text")) if item.get("kind") == "comment" \
                    else f'{emojis.get(item.get("kind"), "")}  {item["name"]}'
                inner.addWidget(_text(did, "font-weight:600;"))
                inner.addWidget(_text(item.get("title") or "", "font-size:12px;", True))
            box.addWidget(card)
        for poll in social.get("polls") or []:
            box.addWidget(self._poll(poll))
        box.addWidget(_button("＋  " + L("Demander à mes amis quoi regarder"), lambda: PollDialog(self, self.account).open()))

        def card(title):
            frame = QFrame()
            frame.setObjectName("card")
            inner = QVBoxLayout(frame)
            inner.addWidget(_text(title, "font-size:16px; font-weight:700;"))
            box.addWidget(frame)
            return inner
        mine = (social.get("moods") or {}).get(self.account.profile["id"]) or {}
        inner, words, row = card(L("Mon humeur")), QLineEdit(mine.get("text", "")), QHBoxLayout()
        words.setMaxLength(60)
        words.setPlaceholderText(L("Quelques mots (facultatif)"))
        for emoji in MOODS:
            button = _button(emoji, lambda e=emoji: self.account.exchange("mood", self._report, emoji=e, text=words.text()))
            button.setCheckable(True)
            button.setChecked(mine.get("emoji") == emoji)
            button.setStyleSheet(theme.toggle() + "QPushButton{font-size:18px; padding:5px;}")
            row.addWidget(button)
        inner.addWidget(words)
        inner.addLayout(row)
        inner.addWidget(_text(L("Vos amis la voient pendant 24 heures."), "font-size:12px;", True))
        if mine:
            inner.addWidget(_button(L("Retirer mon humeur"), lambda: self.account.exchange("mood", self._report, emoji="", text="")))
        if social.get("inbox"):
            inner = card(L("Conseils de mes amis"))
            for item in social["inbox"]:
                line, texts = QHBoxLayout(), QVBoxLayout()
                line.addWidget(_photo(item["author"], 38))
                texts.addWidget(_text(L("{name} vous conseille", name=item["author"]["name"]), "font-size:12px;", True))
                texts.addWidget(_text(item["title"], "font-weight:700;"))
                if item.get("note"):
                    texts.addWidget(_text(item["note"], muted=True))
                line.addLayout(texts, 1)

                def find(title=item["title"]):
                    self.accept()
                    self.window_.open_page("download")
                    self.window_.download.search_for(title)
                line.addWidget(_button(L("Chercher"), find))
                line.addWidget(_button("✕", lambda i=item["id"]: self.account.exchange("dismiss", self._report, item=str(i))))
                inner.addLayout(line)
        if len(social.get("ranking") or []) > 1:
            inner = card(L("Classement de la semaine"))
            for k, person in enumerate(social["ranking"]):
                line = QHBoxLayout()
                bold = "font-weight:800;" if person.get("mine") else ""
                line.addWidget(_text(("🥇", "🥈", "🥉")[k] if k < 3 else str(k + 1)))
                line.addWidget(_text(L("Vous") if person.get("mine") else person["name"], bold), 1)
                line.addWidget(_text(spent(float(person.get("seconds") or 0)), muted=True))
                inner.addLayout(line)

    def _consent(self):
        card = QFrame()
        card.setObjectName("card")
        box = QVBoxLayout(card)
        choice = QCheckBox(L("Montrer mes tops à mes amis"))
        choice.setChecked(self.account.share_top)
        choice.clicked.connect(lambda on: self.account.set_share_top(on, self._report))
        box.addWidget(choice)
        box.addWidget(_text(L("Vos amis verront vos titres les plus écoutés et regardés des 30 derniers jours, et le temps passé. Jamais le Coffre, les fichiers ni les liens. Vous pouvez arrêter quand vous voulez : tout est effacé du serveur."), "font-size:12px;", True))
        if self.account.share_top:
            box.addWidget(_button(L("Voir ce que mes amis voient"), lambda: self._friend(self.account.profile)))
        return card

    def _friend(self, person):
        FriendDialog(self, self.window_, self.account, person).open()

    def _more(self, *actions):
        button = QPushButton("⋯")
        button.setFixedWidth(44)
        menu = QMenu(button)
        for text, action in actions:
            menu.addAction(text, action)
        button.clicked.connect(lambda _c=False: menu.exec(button.mapToGlobal(button.rect().bottomLeft())))
        return button

    def _person(self, person, side):
        card = QFrame()
        card.setObjectName("card")
        row = QHBoxLayout(card)
        row.addWidget(_photo(person))
        names = QVBoxLayout()
        names.setSpacing(1)
        names.addWidget(_text(person.get("name") or "", "font-weight:700;"))
        mood = ((self.account.social or {}).get("moods") or {}).get(person.get("id"))
        if mood:
            names.addWidget(_text((mood.get("emoji", "") + " " + mood.get("text", "")).strip()))
        best = self.account.week_of.get(person.get("id"))
        if best:
            names.addWidget(_text(("▶  " if best.get("video") else "♫  ") + (best.get("title") or ""), f"color:{theme.accent()}; font-size:12px;"))
        else:
            names.addWidget(_text("@" + (person.get("handle") or ""), muted=True))
        row.addLayout(names, 1)
        if any(person.get("id") == friend.get("id") for friend in self.account.people["friends"]):
            row.addWidget(_button(L("Voir"), lambda: self._friend(person)))
            if self.account.social:
                row.addWidget(_button(L("Conseiller un titre"), lambda: AdviseDialog(self, self.window_, self.account, person).open()))
        for widget in side:
            row.addWidget(widget)
        return card

    def _post(self, post):
        card = QFrame()
        card.setObjectName("card")
        row = QHBoxLayout(card)
        author = post.get("author") or {}
        row.addWidget(_photo(author), 0, Qt.AlignmentFlag.AlignTop)
        texts = QVBoxLayout()
        texts.setSpacing(3)
        did = L("a donné son avis") if post.get("kind") != "activity" else L("a regardé") if post.get("video") else L("a écouté")
        when = datetime.datetime.fromtimestamp(post.get("date") or 0).strftime("%d/%m/%Y · %H:%M")
        texts.addWidget(_text(f'{author.get("name")} {did}', "font-weight:700;"))
        texts.addWidget(_text(post.get("title") or "", "font-size:15px;"))
        stars = min(5, max(0, int(post.get("stars") or 0)))
        if stars:
            texts.addWidget(_text("★" * stars + "☆" * (5 - stars), f"color:{theme.accent()}; font-size:16px;"))
        known = ((self.account.social or {}).get("ratings") or {}).get((post.get("title") or "").lower()) if stars else None
        if known:
            texts.addWidget(_text(L("Entre amis : ★ {note} ({n} avis)", note=str(known["average"]).replace(".", ","), n=known["count"]), "font-size:12px;", True))
        if post.get("text"):
            texts.addWidget(_text(post["text"], muted=True))
        texts.addWidget(_text(when, "font-size:11px;", True))
        self._reactions(texts, post)
        title = post.get("title") or ""
        tools = QHBoxLayout()
        tools.addWidget(_button(L("Chercher"), lambda: self._find(title)))
        kept = title in self.account.later()
        tools.addWidget(_button(("✓  " if kept else "＋  ") + L("À découvrir"), lambda: self.account.keep(title, not kept)))
        if self.account.social and self.account.people["friends"]:
            tools.addWidget(self._advise(title, bool(post.get("video"))))
        tools.addStretch(1)
        texts.addLayout(tools)
        if self.account.social:
            self._replies(texts, post)
        row.addLayout(texts, 1)
        if post.get("mine"):
            change = [(L("Modifier mon avis"), lambda: ReviewDialog(self, self.account, post, lambda _e: self.account.load(self._report)).open())] \
                if post.get("kind") != "activity" else []
            more = self._more(*change, (L("Supprimer"), lambda: self._act("unpost", post=post["id"])))
        else:
            more = self._more((L("Signaler"), lambda: self._act("report", id=author["id"], post=post["id"])),
                              (L("Bloquer"), lambda: self._act("block", id=author["id"])))
        row.addWidget(more, 0, Qt.AlignmentFlag.AlignTop)
        return card

    def _advise(self, title, video):
        """Envoyer ce titre à un ami en deux clics."""
        button = QPushButton(L("Conseiller"))
        menu = QMenu(button)

        def send(friend):
            self.account.exchange("suggest", lambda error: (self._report(error), error or self.window_.toast(L("Titre conseillé."))),
                                  id=friend["id"], title=title[:160], video=video, note="")
        for friend in self.account.people["friends"]:
            menu.addAction(friend.get("name") or "", lambda f=friend: send(f))
        button.clicked.connect(lambda _c=False: menu.exec(button.mapToGlobal(button.rect().bottomLeft())))
        return button

    def _search(self):
        if len(self.query.strip(" @")) < 3:
            return

        def done(result, error):
            self._report(error)
            self.found = None if error else result.get("people") or []
        self.account.call("search", done, q=self.query)
