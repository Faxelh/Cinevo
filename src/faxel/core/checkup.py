"""Bilan de santé : ce qui peut gêner Cinevo sur cet appareil, et le ménage sans risque.

Chaque point porte une clé ; l'application écrit la phrase. Rien n'est supprimé de la bibliothèque : un fichier
introuvable est peut-être sur une carte ou un disque débranché."""

import datetime
import os
import shutil
import threading

from faxel.core import config

LOW, TIGHT = 500 * 1024 * 1024, 2 * 1024 * 1024 * 1024
OLD_ENGINE = 45                 # jours


def _size(path):
    total = 0
    for folder, _dirs, names in os.walk(path):
        for name in names:
            try:
                total += os.path.getsize(os.path.join(folder, name))
            except OSError:
                pass
    return total


def leftovers(known):
    """Dossiers de téléchargement dont la file ne se sert plus (fermeture brutale, batterie vide)."""
    try:
        return [os.path.join(config.WORK_DIR, name) for name in os.listdir(config.WORK_DIR) if name not in known]
    except (OSError, TypeError):
        return []


def clean(known):
    """Efface ces restes ; renvoie la place rendue."""
    freed = 0
    for path in leftovers(known):
        size = _size(path) if os.path.isdir(path) else 0
        shutil.rmtree(path, ignore_errors=True)
        freed += 0 if os.path.exists(path) else size
    return freed


def clean_later(known, delay=90):
    """Une fois par ouverture, bien après le démarrage."""
    timer = threading.Timer(delay, lambda: clean(known()))
    timer.daemon = True
    timer.start()
    return timer


def engine_age(version, today=None):
    """Âge en jours de yt-dlp, dont la version est une date (2026.12.12)."""
    try:
        year, month, day = (int(part) for part in str(version).split(".")[:3])
        return max(0, ((today or datetime.date.today()) - datetime.date(year, month, day)).days)
    except ValueError:
        return None


def look(entries, known, failed, version):
    """[{key, level (ok, warn, bad), count, size}] ; `failed` : téléchargements en échec."""
    points = []

    def point(key, level, count=0, size=0):
        points.append({"key": key, "level": level, "count": count, "size": size})
    free = shutil.disk_usage(config.DOCUMENTS_DIR).free
    point("storage", "bad" if free < LOW else "warn" if free < TIGHT else "ok", size=free)
    missing = empty = 0
    for entry in entries:
        path = entry.get("filepath") or ""
        try:
            empty += os.path.isfile(path) and os.path.getsize(path) == 0
            missing += not os.path.exists(path)
        except OSError:
            missing += 1
    point("library", "warn" if missing else "ok", missing or len(entries))
    if empty:
        point("empty", "warn", empty)
    rest = sum(_size(path) for path in leftovers(known))
    point("leftovers", "warn" if rest > 1024 * 1024 else "ok", size=rest)
    point("queue", "warn" if failed else "ok", failed)
    age = engine_age(version)
    if age is not None:
        point("engine", "warn" if age > OLD_ENGINE else "ok", age)
    saved = all(os.path.exists(path + config.COPY) for path in (config.HISTORY_FILE, config.PLAYLISTS_FILE) if os.path.exists(path))
    point("copies", "ok" if saved else "warn")
    return points
