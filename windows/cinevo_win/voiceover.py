"""Doublage simple : Windows lit les sous-titres affichés, dans leur langue, et la voix d'origine se tait.
Il ne démarre que si on le demande, et s'arrête à la vidéo suivante."""

import re

from PySide6.QtCore import QObject

from faxel.core import voices

COUNTRY = voices.COUNTRY


def language_of(cues, path=""):
    """« film.es.srt » le dit ; sinon on le lit dans le texte."""
    match = re.search(r"\.([a-z]{2,3})(?:[-_.][\w-]+)*\.(?:srt|vtt)$", path or "", re.I)
    known = voices.short(match.group(1)) if match else ""
    # « es.ia », « fr-orig » : seul un vrai code de langue compte.
    if known and (known in COUNTRY or known in ("it", "nl", "pl", "tr", "sv", "uk", "ro", "el", "cs", "he")):
        return known
    return voices.guess(" ".join(cue[2] for cue in cues[:80]))


def name(code):
    from .pages.chooser import language_name
    return language_name(code)


def spoken(text):
    """Le texte à dire : sans les bruits entre crochets, les notes de musique ni les tirets."""
    text = re.sub(r"\[[^\]]*\]|\([^)]*\)|♪", " ", text)
    return " ".join(re.sub(r"^\s*[-–]\s*", "", line) for line in text.split("\n")).strip()


def pace(text, seconds):
    """Vitesse de -1 à 1 : un peu plus vite quand la réplique est longue pour sa durée."""
    return max(0.0, min(0.5, (len(text) / max(0.8, seconds) / 15 - 1) * 0.6))


class Voiceover(QObject):
    def __init__(self, parent, audio):
        super().__init__(parent)
        self.audio, self.engine, self.active, self.language, self._said, self._was_muted = audio, None, False, "", None, False

    def start(self, language):
        """Vrai si une voix de cette langue est installée et prête."""
        self.stop()
        try:
            if self.engine is None:
                from PySide6.QtTextToSpeech import QTextToSpeech
                self.engine = QTextToSpeech(self)
            places = [place for place in self.engine.availableLocales() if place.name().split("_")[0] == language]
        except (ImportError, RuntimeError):
            return False
        if not places:
            return False
        home = f"{language}_{COUNTRY.get(language, '')}"
        self.engine.setLocale(next((place for place in places if place.name() == home), places[0]))
        self.language, self.active, self._said, self._was_muted = language, True, None, self.audio.isMuted()
        self.audio.setMuted(True)
        return True

    def stop(self):
        if self.engine is not None:
            self.engine.stop()
        if self.active:
            self.active = False
            self.audio.setMuted(self._was_muted)

    def hush(self):
        """Pause ou saut dans la vidéo : la voix se tait et reprendra à la réplique suivante."""
        self._said = None
        if self.engine is not None:
            self.engine.stop()

    def follow(self, cue, at):
        if not self.active or cue is None or cue is self._said or cue == self._said:
            return
        self._said = cue
        # Réplique presque finie (on vient d'arriver dedans) : on la saute plutôt que de parler en retard.
        text = spoken(cue[2])
        if text and at <= cue[0] + (cue[1] - cue[0]) * 0.6:
            self.engine.setRate(pace(text, cue[1] - cue[0]))
            self.engine.say(text)
