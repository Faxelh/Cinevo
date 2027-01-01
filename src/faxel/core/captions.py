"""Sous-titres .srt / .vtt : lecture robuste (encodages), recherche automatique à côté de la vidéo."""

import os
import re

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


def read(path):
    try:
        with open(path, "rb") as handle:
            return parse(decode(handle.read()))
    except OSError:
        return []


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


def language(path):
    """Code de langue dans le nom (« Film.fr.srt », « Film.es.ia.srt »), sinon ''."""
    for part in reversed(os.path.basename(path).lower().split(".")[1:-1]):
        if re.fullmatch(r"[a-z]{2}(-[a-z0-9]{2,4})?", part) and part != "ia":
            return part
    return ""


def label(path, video_path):
    """Nom court : ce qui distingue ce fichier de celui de la vidéo."""
    stem, video = os.path.splitext(os.path.basename(path))[0], os.path.splitext(os.path.basename(video_path))[0]
    rest = stem[len(video):].strip(" ._-") if stem.lower().startswith(video.lower()) else stem
    return (rest or os.path.splitext(path)[1][1:]).upper() if len(rest) <= 3 else rest


def together(first, second):
    """Deux langues à l'écran : chaque réplique, avec celle de l'autre langue au même moment dessous."""
    out, at = [], 0
    for start, end, text in first:
        while at < len(second) and second[at][1] <= start:
            at += 1
        below, n = [], at
        while n < len(second) and second[n][0] < end:
            shared = min(end, second[n][1]) - max(start, second[n][0])
            if shared > 0.4 * min(end - start, second[n][1] - second[n][0]):
                below.append(second[n][2].replace("\n", " "))
            n += 1
        out.append((start, end, "\n".join([text] + ([" ".join(below)] if below else []))))
    return out
