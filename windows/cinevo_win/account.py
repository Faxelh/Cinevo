"""Cinevo Pro sur Windows : la session du compte (facultatif) et les appels au serveur.

La session est chiffrée par Windows pour ce compte d'ordinateur (DPAPI) ; le mot de passe n'est jamais enregistré."""

import base64
import json
import sys
import time

from PySide6.QtCore import QBuffer, QByteArray, QIODevice, QObject, QSettings, Qt, Signal
from PySide6.QtGui import QImage

from .i18n import L

_KEY = "account/session"


def _protect(data, reverse=False):
    """Chiffre (ou déchiffre) avec la clé de la session Windows. Ailleurs (essais), rien n'est gardé sur le disque."""
    if not sys.platform.startswith("win"):
        return None
    import ctypes
    from ctypes import wintypes

    class Blob(ctypes.Structure):
        _fields_ = [("size", wintypes.DWORD), ("data", ctypes.POINTER(ctypes.c_char))]

    crypt, kernel = ctypes.WinDLL("crypt32"), ctypes.WinDLL("kernel32")
    kernel.LocalFree.argtypes = [ctypes.c_void_p]
    buffer = ctypes.create_string_buffer(data, len(data))
    source, target = Blob(len(data), ctypes.cast(buffer, ctypes.POINTER(ctypes.c_char))), Blob()
    work = crypt.CryptUnprotectData if reverse else crypt.CryptProtectData
    if not work(ctypes.byref(source), None, None, None, None, 1, ctypes.byref(target)):
        return None
    try:
        return ctypes.string_at(target.data, target.size)
    finally:
        kernel.LocalFree(ctypes.cast(target.data, ctypes.c_void_p))


def _load():
    try:
        clear = _protect(base64.b64decode(QSettings().value(_KEY, "") or ""), True)
        return clear.decode() if clear else ""
    except (ValueError, UnicodeDecodeError, OSError):
        return ""


def _store(session):
    secret = _protect(session.encode()) if session else None
    if secret:
        QSettings().setValue(_KEY, base64.b64encode(secret).decode())
    else:
        QSettings().remove(_KEY)


def message(code):
    texts = {
        "reseau": L("Pas de connexion au serveur. Réessayez."),
        "identifiants": L("Identifiant ou mot de passe incorrect."),
        "a_confirmer": L("Confirmez d'abord votre e-mail : touchez le lien reçu."),
        "deja_inscrit": L("Un compte existe déjà avec cet e-mail : connectez-vous."),
        "mot_de_passe": L("Choisissez un mot de passe plus solide : 8 caractères au moins."),
        "email": L("Cet e-mail n'est pas valide."),
        "patience": L("Trop d'essais. Attendez quelques minutes."),
        "trop": L("Trop d'essais. Attendez quelques minutes."),
        "conditions": L("Cochez la case pour continuer."),
        "pseudo_pris": L("Ce nom d'utilisateur est déjà pris."),
        "pseudo_invalide": L("Nom d'utilisateur : 3 à 24 lettres sans accent, chiffres, points ou tirets bas."),
        "introuvable": L("Cette personne est introuvable."),
        "lien": L("Ce n'est pas le bon lien. Collez le lien entier de l'e-mail, ou le code."),
        "lien_expire": L("Ce lien a déjà servi ou a expiré. Demandez-en un nouveau."),
        "meme_mot_de_passe": L("Choisissez un mot de passe différent de l'ancien."),
        "suspendu": L("Ce compte est suspendu."),
        "connexion": L("Session terminée : reconnectez-vous."),
    }
    return texts.get(code) or L("Le serveur n'a pas répondu comme prévu. Réessayez.")


class Account(QObject):
    """Sans compte, rien ne part sur le réseau."""
    changed = Signal()

    def __init__(self, engine, space):
        super().__init__()
        self.engine, self.space = engine, space
        self.session = _load()
        self.signed, self.restored, self.loaded = bool(self.session), False, False
        self.profile, self.email, self.requests = None, "", 0
        self._sent = 0.0
        self.people = {"friends": [], "incoming": [], "outgoing": [], "blocked": []}
        self.posts = []
        # Tops de la semaine : du cercle, et de chaque ami (par identifiant).
        self.share_top, self.week_top, self.week_of = False, [], {}
        # Réactions, humeurs, conseils et classement ; None tant que le serveur ne les propose pas.
        self.social = None

    def call(self, action, done=None, **values):
        """`done(réponse, message d'erreur ou None)`."""
        def finish(result):
            if "session" in result:
                self.session = result["session"]
                _store(self.session)
            if "signed" in result:
                self.signed, self.email = bool(result["signed"]), result.get("email") or ""
                if not self.signed:
                    self.profile, self.requests, self.loaded, self.posts = None, 0, False, []
                    self.people = {key: [] for key in self.people}
                    self.share_top, self.week_top, self.week_of, self.social = False, [], {}, None
            if "profile" in result:
                self.profile, self.requests, self.loaded = result["profile"], int(result.get("requests") or 0), True
                # Aucun nom choisi sur ce PC : celui du compte sert partout (accueil, vœux…).
                if self.profile and self.profile.get("name") and not QSettings().value("profile/name", ""):
                    QSettings().setValue("profile/name", self.profile["name"])
            code = result.get("failure") or ("serveur" if result.get("error") else None)
            if done:
                done(result, message(code) if code else None)
            self.changed.emit()
        self.engine.call_async("account", finish, **dict(values, do=action))

    def restore(self, done=None):
        if not self.signed:
            return
        if self.restored:
            self.call("me", lambda _r, error: done and done(error))
            return

        def finish(_result, error):
            self.restored = error is None
            if done:
                done(error)
        self.call("restore", finish, session=self.session)

    def load(self, done=None):
        def people(result, error):
            if not error:
                self.people = {key: result.get(key) or [] for key in self.people}
                self.requests = len(self.people["incoming"])
            if done and error:
                done(error)

        def feed(result, error):
            if not error:
                self.posts = result.get("posts") or []
            if done and error:
                done(error)
        self.share_recent()
        self.call("friends", people)
        self.call("feed", feed)
        self.load_circle(done)
        self.load_social()

    # -- entre amis ---------------------------------------------------------------

    def load_social(self):
        def finish(result, error):
            if not error:
                self.social = result
        self.call("social", finish)

    # -- à découvrir (sur cet ordinateur seulement) -------------------------------------

    @staticmethod
    def later():
        """Titres repérés chez ses amis, le plus récent d'abord."""
        try:
            return [str(title) for title in json.loads(QSettings().value("account/later", "[]") or "[]")]
        except (TypeError, ValueError):
            return []

    def keep(self, title, on):
        titles = [t for t in self.later() if t != title]
        QSettings().setValue("account/later", json.dumps(([title] if on else []) + titles[:99]))
        self.changed.emit()

    def fresh_news(self):
        """Ce que ses amis ont fait de ses avis depuis la dernière visite du fil."""
        seen = float(QSettings().value("account/newsSeen", 0) or 0)
        return [n for n in (self.social or {}).get("news") or [] if float(n.get("date") or 0) > seen]

    def news_read(self):
        dates = [float(n.get("date") or 0) for n in (self.social or {}).get("news") or []]
        if dates:
            QSettings().setValue("account/newsSeen", max(dates))

    def exchange(self, action, done=None, **values):
        """Réagir, donner son humeur, conseiller un titre… puis relire ce qui a changé."""
        def finish(_result, error):
            if not error:
                self.load_social()
            if done:
                done(error)
        self.call(action, finish, **values)

    # -- tops -------------------------------------------------------------------

    def load_circle(self, done=None):
        def finish(result, error):
            if not error:
                self._want(result.get("share"))
                self.week_top, self.week_of = result.get("top") or [], result.get("friends") or {}
                self.sync_tops()
            elif done:
                done(error)
        self.call("circle", finish)

    def _want(self, on):
        self.share_top = bool(on)
        QSettings().setValue("account/tops", self.share_top)

    def set_share_top(self, on, done=None):
        """Ce que la personne accepte de montrer. Arrêter efface tout du serveur."""
        def finish(result, error):
            if not error:
                self._want(result.get("share"))
                self.sync_tops(True, lambda *_: self.load_circle()) if self.share_top else self.load_circle()
            if done:
                done(error)
        self.call("share_top", finish, on=bool(on))

    def sync_tops(self, force=False, done=None):
        """Envoie les titres et le temps passé (30 jours), dix minutes au moins après le dernier envoi."""
        if not self.profile or not self.share_top or (not force and time.time() - self._sent < 600):
            return
        self._sent = time.time()
        events = [{key: event[key] for key in ("title", "video", "start", "seconds")} for event in self.space.journal.events]
        self.call("plays", done, events=events)

    def keep_tops_fresh(self):
        """À l'ouverture, seulement si la personne montre ses tops : ses amis voient des titres récents."""
        if self.profile and QSettings().value("account/tops", False, type=bool):
            self.load_circle()

    def start_sharing(self):
        QSettings().setValue("account/activity", time.time())

    def share_recent(self):
        """Ce qui a été regardé depuis la dernière fois (une minute au moins), si la personne l'a demandé. Les titres seulement."""
        if not self.profile or not self.profile.get("share_activity"):
            return
        since = float(QSettings().value("account/activity", 0) or 0)
        self.start_sharing()
        if since <= 0:
            return
        recent = [e for e in self.space.journal.events if e["start"] > since and e["seconds"] >= 60]
        for event in recent[:5]:
            self.call("post", None, kind="activity", title=event["title"], video=bool(event["video"]))


def avatar(path):
    """La photo de profil, réduite à une vignette."""
    image = QImage(path) if path else QImage()
    if image.isNull():
        return ""
    image = image.scaled(128, 128, Qt.AspectRatioMode.KeepAspectRatioByExpanding, Qt.TransformationMode.SmoothTransformation)
    image = image.copy((image.width() - 128) // 2, (image.height() - 128) // 2, 128, 128)
    data = QByteArray()
    buffer = QBuffer(data)
    buffer.open(QIODevice.OpenModeFlag.WriteOnly)
    image.save(buffer, "JPG", 60)
    text = base64.b64encode(bytes(data)).decode()
    return text if len(text) <= 24000 else ""
