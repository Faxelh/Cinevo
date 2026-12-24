"""Connexions d'un onglet privé du navigateur.

Un téléchargement lancé depuis un onglet privé se sert des connexions de cet onglet,
jamais de celles du compte habituel. Elles restent en mémoire : rien n'est écrit sur
l'appareil, et tout est oublié quand on quitte la navigation privée (les téléchargements
déjà lancés gardent les leurs jusqu'à la fin).
"""

import collections
import contextlib
import threading

from faxel.core import platforms

_LIMIT = 600                # une grande playlist lancée en privé tient dedans
_lock = threading.Lock()
_by_url = collections.OrderedDict()
_local = threading.local()


def remember(url, text):
    """`text` : cookies au format Netscape ; vide si l'onglet privé n'en a aucun."""
    key = platforms.normalize_url(url or "")
    if not key:
        return
    with _lock:
        _by_url.pop(key, None)
        _by_url[key] = text or ""
        while len(_by_url) > _LIMIT:
            _by_url.popitem(last=False)


def lookup(url):
    """Les connexions privées de ce lien ; None s'il ne vient pas d'un onglet privé."""
    with _lock:
        return _by_url.get(platforms.normalize_url(url or ""))


def forget():
    with _lock:
        _by_url.clear()


def current():
    return getattr(_local, "text", None)


@contextlib.contextmanager
def using(text):
    """Le temps d'une analyse ou d'un téléchargement, dans ce fil seulement."""
    before = current()
    _local.text = text
    try:
        yield
    finally:
        _local.text = before
