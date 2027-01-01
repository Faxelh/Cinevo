"""Sous-titres de la version Windows : le moteur lit les fichiers, ici on les adapte à l'écran."""

import bisect

from faxel.core import captions
from faxel.core.captions import EXTENSIONS, decode, find, parse  # noqa: F401
from faxel.core.pacing import comfort, spoken  # noqa: F401


def load(path):
    cues = captions.read(path)
    from PySide6.QtCore import QLocale, QSettings
    if not cues or not QSettings().value("subtitlePolish", True, type=bool):
        return cues
    return comfort(cues, QLocale().name().startswith("fr"))


def cue_at(cues, seconds):
    """La réplique commencée en dernier, si elle est encore affichée et seule à l'écran."""
    index = bisect.bisect_right(cues, seconds, key=lambda cue: cue[0]) - 1
    if index < 0 or cues[index][1] < seconds or (index and cues[index - 1][1] >= seconds):
        return None
    return cues[index]


def write_srt(cues, path):
    """Répliques en SRT UTF-8, quel que soit le fichier de départ (VTT, Windows-1252…)."""
    def stamp(seconds):
        ms = max(0, round(seconds * 1000))
        return f"{ms // 3600000:02d}:{ms // 60000 % 60:02d}:{ms // 1000 % 60:02d},{ms % 1000:03d}"
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        for number, cue in enumerate(cues, 1):
            handle.write(f"{number}\n{stamp(cue[0])} --> {stamp(cue[1])}\n{cue[2].strip()}\n\n")


def text_at(cues, seconds):
    """Texte affiché à cet instant (recherche par dichotomie)."""
    low, high, found = 0, len(cues) - 1, -1
    while low <= high:
        middle = (low + high) // 2
        if cues[middle][0] <= seconds:
            found = middle
            low = middle + 1
        else:
            high = middle - 1
    lines = []
    for index in range(max(0, found - 3), found + 1):
        start, end, text = cues[index]
        if start <= seconds <= end:
            lines.append(text)
    return "\n".join(lines)
