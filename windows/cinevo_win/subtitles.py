"""Sous-titres .srt / .vtt : lecture robuste (encodages), recherche automatique à côté de la vidéo."""

import bisect
import os
import re

from faxel.core.pacing import comfort, spoken  # noqa: F401

EXTENSIONS = (".srt", ".vtt")
_TIME = re.compile(r"(?:(\d+):)?(\d{1,2}):(\d{2})[.,](\d{1,3})")
_TAG = re.compile(r"<[^>]+>|\{\\[^}]*\}")


def decode(data: bytes) -> str:
    """UTF-8 (avec ou sans BOM), UTF-16, sinon Windows-1252 (fréquent pour les sous-titres français)."""
    if data.startswith(b"\xef\xbb\xbf"):
        return data[3:].decode("utf-8", "replace")
    if data.startswith(b"\xff\xfe") or data.startswith(b"\xfe\xff"):
        return data.decode("utf-16", "replace")
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return data.decode("cp1252", "replace")


def _seconds(text):
    match = _TIME.search(text)
    if not match:
        return None
    h, m, s, ms = match.groups()
    return int(h or 0) * 3600 + int(m) * 60 + int(s) + int(ms.ljust(3, "0")) / 1000


def parse(text):
    """Liste triée de (début, fin, texte)."""
    cues = []
    blocks = re.split(r"\n\s*\n", text.replace("\r\n", "\n").replace("\r", "\n").lstrip("\ufeff"))
    for block in blocks:
        lines = [line for line in block.split("\n") if line.strip()]
        timing = next((i for i, line in enumerate(lines) if "-->" in line), None)
        if timing is None:
            continue
        left, right = lines[timing].split("-->", 1)
        start, end = _seconds(left), _seconds(right)
        body = "\n".join(_TAG.sub("", line).strip() for line in lines[timing + 1:]).strip()
        if start is not None and end is not None and body:
            cues.append((start, max(end, start + 0.2), body))
    cues.sort(key=lambda cue: cue[0])
    return cues


def load(path):
    try:
        with open(path, "rb") as handle:
            cues = parse(decode(handle.read()))
    except OSError:
        return []
    from PySide6.QtCore import QLocale, QSettings
    if not QSettings().value("subtitlePolish", True, type=bool):
        return cues
    return comfort(cues, QLocale().name().startswith("fr"))


def cue_at(cues, seconds):
    """La réplique commencée en dernier, si elle est encore affichée et seule à l'écran."""
    index = bisect.bisect_right(cues, seconds, key=lambda cue: cue[0]) - 1
    if index < 0 or cues[index][1] < seconds or (index and cues[index - 1][1] >= seconds):
        return None
    return cues[index]


def find(video_path):
    """Fichiers de sous-titres posés à côté de la vidéo (même nom, ou dossier « Subs »)."""
    folder, name = os.path.split(video_path)
    stem = os.path.splitext(name)[0].lower()
    found = []
    candidates = [folder] + [os.path.join(folder, sub) for sub in ("Subs", "subs", "Sous-titres", "subtitles")]
    for place in candidates:
        try:
            names = os.listdir(place)
        except OSError:
            continue
        for other in sorted(names):
            low = other.lower()
            # « Épisode 1 » ne prend pas les sous-titres de « Épisode 10 ».
            same = low.startswith(stem) and not low[len(stem):len(stem) + 1].isalnum()
            if low.endswith(EXTENSIONS) and (same or place != folder):
                path = os.path.join(place, other)
                if not any(os.path.normcase(path) == os.path.normcase(known) for _rank, known in found):
                    found.append((0 if same else 1, path))
    return [path for _rank, path in sorted(found, key=lambda item: item[0])]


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
