"""Programmation : télécharger tout seul les nouveaux épisodes d'une série, d'une chaîne ou d'une playlist, ou lancer
des téléchargements à une heure choisie. Une seule petite liste, gardée sur l'appareil.

L'app appelle tick() de temps en temps ; rien ne tourne quand elle est fermée : ce qui était dû part à l'ouverture suivante.
"""

import logging
import os
import threading
import time
import uuid

from . import config, platforms

log = logging.getLogger("faxel.suivi")
_lock = threading.RLock()
_busy = threading.Lock()
MOST_NEW = 30          # par passage : une chaîne qui publie 500 vidéos d'un coup ne remplit pas le disque
MOST_KNOWN = 5000


def _path():
    return os.path.join(config.DATA_DIR, "suivis.json")


def _load():
    data = config.read_json(_path(), [])
    return [item for item in data if isinstance(item, dict) and item.get("id")] if isinstance(data, list) else []


def _save(items):
    config.write_json_atomic(_path(), items)


def _public(item):
    return {key: item.get(key) for key in ("id", "kind", "url", "title", "media_type", "quality", "every", "next", "last",
                                           "added", "error", "paused")} | {"count": len(item.get("items") or [])}


def listing():
    with _lock:
        return [_public(item) for item in sorted(_load(), key=lambda i: i.get("next") or 0)]


def follow(url, title, known, media_type="video", quality=None, options=None, every=24, now=None):
    """`known` : les adresses déjà vues ; seules celles qui paraîtront ensuite seront téléchargées."""
    now = time.time() if now is None else now
    every = min(24 * 30, max(1, int(every or 24)))
    with _lock:
        items = _load()
        address = platforms.normalize_url(url)
        item = next((i for i in items if i["kind"] == "follow" and platforms.normalize_url(i["url"]) == address), None)
        if item is None:
            item = {"id": uuid.uuid4().hex[:12], "kind": "follow", "url": url, "known": [], "added": 0, "last": now}
            items.append(item)
        seen = dict.fromkeys(item["known"] + [platforms.normalize_url(u) for u in known or [] if u])
        item.update(title=title or url, media_type=media_type, quality=quality, options=options or None, every=every,
                    next=now + every * 3600, known=list(seen)[-MOST_KNOWN:], error="", paused=False)
        _save(items)
        return _public(item)


def later(entries, title, at, media_type="video", quality=None, options=None):
    """Lance `entries` ([{url, title}]) à l'heure `at` (secondes depuis 1970)."""
    entries = [{"url": e["url"], "title": e.get("title")} for e in entries or [] if e.get("url")][:500]
    if not entries:
        return None
    item = {"id": uuid.uuid4().hex[:12], "kind": "once", "url": entries[0]["url"], "title": title or entries[0]["title"] or entries[0]["url"],
            "media_type": media_type, "quality": quality, "options": options or None, "items": entries, "next": float(at), "added": 0, "paused": False}
    with _lock:
        _save(_load() + [item])
    return _public(item)


def remove(ident):
    with _lock:
        _save([item for item in _load() if item["id"] != ident])


def pause(ident, on):
    _update(ident, paused=bool(on))


def _update(ident, **values):
    with _lock:
        items = _load()
        for item in items:
            if item["id"] == ident:
                item.update(values)
        _save(items)


def tick(analyze, start, ident=None, now=None):
    """Fait ce qui est dû (ou seulement `ident`, tout de suite). `analyze(url)` rend les éléments de la liste,
    `start(éléments, suivi)` les met en file. Renvoie [(titre, nombre lancé)]."""
    if not _busy.acquire(blocking=False):
        return []
    done = []
    try:
        clock = time.time() if now is None else now
        with _lock:
            due = [i for i in _load() if (i["id"] == ident if ident else not i.get("paused") and (i.get("next") or 0) <= clock)]
        for item in due:
            if item["kind"] == "once":
                start(item["items"], item)
                remove(item["id"])
                done.append((item["title"], len(item["items"])))
                continue
            try:
                entries = analyze(item["url"])
            except Exception as error:  # noqa: BLE001 — une panne ne doit pas arrêter les autres suivis
                log.info("Suivi impossible : %s", error)
                _update(item["id"], error=str(error)[:300], next=clock + min(item["every"], 6) * 3600)
                continue
            known = set(item["known"])
            fresh = [e for e in entries if e.get("url") and platforms.normalize_url(e["url"]) not in known]
            # Les listes vont souvent du plus récent au plus ancien : on lance dans l'ordre de parution.
            batch = fresh[:MOST_NEW][::-1]
            if batch:
                start([{"url": e["url"], "title": e.get("title")} for e in batch], item)
            seen = dict.fromkeys(item["known"] + [platforms.normalize_url(e["url"]) for e in fresh])
            _update(item["id"], known=list(seen)[-MOST_KNOWN:], last=clock, next=clock + item["every"] * 3600, error="",
                    added=int(item.get("added") or 0) + len(batch))
            if batch or ident:
                done.append((item["title"], len(batch)))
    finally:
        _busy.release()
    return done
