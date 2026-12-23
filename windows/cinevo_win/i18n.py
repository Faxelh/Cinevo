"""Textes de l'interface : français d'origine, traductions reprises de Cinevo iPhone."""

import json
import os
import sys

from PySide6.QtCore import QSettings

LANGUAGES = [("fr", "Français"), ("en", "English"), ("es", "Español"), ("de", "Deutsch"), ("ru", "Русский")]
_tables = {}
_code = "fr"


def _folder():
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
    inner = os.path.join(base, "cinevo_win", "i18n")
    return inner if os.path.isdir(inner) else os.path.join(os.path.dirname(os.path.abspath(__file__)), "i18n")


def _table(code):
    if code not in _tables:
        try:
            with open(os.path.join(_folder(), f"{code}.json"), encoding="utf-8") as handle:
                _tables[code] = json.load(handle)
        except (OSError, ValueError):
            _tables[code] = {}
    return _tables[code]


def init():
    global _code
    saved = QSettings().value("language", "")
    if not saved:
        from PySide6.QtCore import QLocale
        saved = QLocale.system().name()[:2]
    _code = saved if saved in dict(LANGUAGES) else "fr"


def code():
    return _code


def set_language(value):
    global _code
    _code = value if value in dict(LANGUAGES) else "fr"
    QSettings().setValue("language", _code)


def L(french, **values):
    """Comme L(…) sur iPhone : le texte français sert de clé ; {nom} est remplacé par la valeur."""
    text = french
    if _code != "fr":
        text = _table(_code).get(french) or _table("en").get(french) or french
    for key, value in values.items():
        text = text.replace("{" + key + "}", str(value))
    return text
