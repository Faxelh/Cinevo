"""Mains libres : quelques ordres, précédés d'un mot d'appel (« cinéma, pause ») pour ne pas obéir aux dialogues du film.

Même calcul que VoiceOrders.swift et VoiceOrders.kt (essais communs : tests/fixtures/orders.txt)."""

import re
import unicodedata

WAKE = {"fr": "cinema", "en": "cinema", "es": "cine", "de": "kino", "ru": "кино"}
WORDS = {
    "fr": {"pause": ("pause", "stop"), "play": ("lecture", "continue", "reprends"), "forward": ("avance",), "back": ("recule", "arrière"),
           "next": ("suivant", "suivante"), "louder": ("plus fort",), "quieter": ("moins fort",)},
    "en": {"pause": ("pause", "stop"), "play": ("play", "continue", "resume"), "forward": ("forward",), "back": ("back", "rewind"),
           "next": ("next",), "louder": ("louder",), "quieter": ("quieter",)},
    "es": {"pause": ("pausa", "para"), "play": ("sigue", "continúa"), "forward": ("avanza", "adelante"), "back": ("atrás", "retrocede"),
           "next": ("siguiente",), "louder": ("más alto",), "quieter": ("más bajo",)},
    "de": {"pause": ("pause", "stopp"), "play": ("weiter", "abspielen"), "forward": ("vor", "vorwärts"), "back": ("zurück",),
           "next": ("nächstes", "nächste"), "louder": ("lauter",), "quieter": ("leiser",)},
    "ru": {"pause": ("пауза", "стоп"), "play": ("продолжить", "играй"), "forward": ("вперёд",), "back": ("назад",),
           "next": ("следующее", "дальше"), "louder": ("громче",), "quieter": ("тише",)},
}


def plain(text):
    text = unicodedata.normalize("NFD", str(text).lower())
    return "".join(c for c in text if not unicodedata.combining(c))


def parse(text, language):
    """(ordre, rang du mot d'appel) pour le dernier ordre dit, ou None. Le rang évite d'obéir deux fois à la même phrase."""
    if language not in WORDS:
        return None
    tokens = re.findall(r"\w+", plain(text))
    wake, rank, found = WAKE[language], 0, None
    for i, token in enumerate(tokens):
        if token != plain(wake):
            continue
        rank += 1
        after = " ".join(tokens[i + 1:i + 3])
        for order, phrases in WORDS[language].items():
            if any(after == p or after.startswith(p + " ") for p in map(plain, phrases)):
                found = (order, rank)
    return found


def phrases(language):
    """Toutes les phrases à reconnaître (pour un moteur qui n'écoute que celles-là)."""
    wake = {"fr": "cinéma"}.get(language, WAKE.get(language, ""))
    return [f"{wake} {phrase}" for options in WORDS.get(language, {}).values() for phrase in options]
