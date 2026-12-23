"""Séries et films : « Ma série S01E02 », « 1x02 », « Saison 1 Épisode 2 »… comme sur iPhone."""

import os
import re

_PATTERNS = [
    re.compile(r"^(?P<name>.*?)[ ._\-\[(]*s(?P<s>\d{1,2})[ ._-]?e(?P<e>\d{1,3})", re.I),
    re.compile(r"^(?P<name>.*?)[ ._\-\[(]*(?<!\d)(?P<s>\d{1,2})x(?P<e>\d{2,3})(?!\d)", re.I),
    re.compile(r"^(?P<name>.*?)[ ._\-]*saison[ ._-]?(?P<s>\d{1,2}).*?[ée]pisode[ ._-]?(?P<e>\d{1,3})", re.I),
    re.compile(r"^(?P<name>.*?)[ ._\-]*season[ ._-]?(?P<s>\d{1,2}).*?episode[ ._-]?(?P<e>\d{1,3})", re.I),
]
FILM_SECONDS = 40 * 60


def parse(name):
    """(série, saison, épisode) ou None."""
    stem = os.path.splitext(os.path.basename(name))[0]
    for pattern in _PATTERNS:
        match = pattern.search(stem)
        if match:
            series = re.sub(r"[._]+", " ", match.group("name")).strip(" -_[](")
            if series:
                return series, int(match.group("s")), int(match.group("e"))
    return None


def groups(entries):
    """{nom de série: [entrées triées par saison et épisode]}"""
    found = {}
    for entry in entries:
        info = parse(entry.get("filepath") or entry.get("title") or "")
        if info:
            key = info[0].lower()
            found.setdefault(key, (info[0], []))[1].append((info[1], info[2], entry))
    out = {}
    for _key, (name, items) in found.items():
        if len(items) >= 1:
            out[name] = [entry for _s, _e, entry in sorted(items, key=lambda item: (item[0], item[1]))]
    return dict(sorted(out.items(), key=lambda kv: kv[0].lower()))


def episode_paths(entries):
    return {e.get("filepath") for items in groups(entries).values() for e in items}


def films(entries):
    episodes = episode_paths(entries)
    return [e for e in entries if e.get("filepath") not in episodes and (e.get("duration") or 0) >= FILM_SECONDS]


def neighbours(path, files):
    """Épisodes voisins (pour trouver le générique commun) : les suivants d'abord."""
    info = parse(path)
    if not info:
        return []
    same = [f for f in files if (parse(f) or ("",))[0].lower() == info[0].lower()]
    same.sort(key=lambda f: parse(f)[1:])
    if path not in same:
        return []
    i = same.index(path)
    return same[i + 1:i + 3] + list(reversed(same[max(0, i - 2):i]))
