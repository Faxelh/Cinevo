"""Corbeille : un fichier supprimé reste récupérable 30 jours, puis disparaît.

Ceux du Coffre vont dans une corbeille à part, dans le dossier caché du Coffre : elle n'est montrée que Coffre ouvert."""

import os
import shutil
import threading
import time
import uuid

from faxel.core import config

FOLDER = ".corbeille"               # nom caché : ni la Bibliothèque ni l'app Fichiers ne le montrent
DAYS = 30
_lock = threading.RLock()


def _file():
    return os.path.join(config.DATA_DIR, "corbeille.json")


def _load():
    data = config.read_json(_file(), {})
    data = data if isinstance(data, dict) else {}
    items = [i for i in data.get("items") or [] if isinstance(i, dict) and i.get("id") and i.get("stored") and i.get("origin")
             and isinstance(i.get("at"), (int, float))]
    return {"on": data.get("on") is not False, "items": items}


def _save(state):
    config.write_json_atomic(_file(), state)


def _short(path):
    """Chemin relatif à Documents : ce dossier change de nom à chaque mise à jour sur iPhone."""
    base = config.DOCUMENTS_DIR.rstrip("/\\") + os.sep
    return path[len(base):] if path.startswith(base) else path


def _full(path):
    return path if os.path.isabs(path) else os.path.join(config.DOCUMENTS_DIR, path)


def _erase(path):
    """Vrai si plus rien n'occupe la place."""
    try:
        if os.path.isdir(path) and not os.path.islink(path):
            shutil.rmtree(path)
        elif os.path.lexists(path):
            os.remove(path)
    except OSError:
        return False
    return True


def _weight(path):
    try:
        if os.path.isdir(path):
            return sum(os.path.getsize(os.path.join(folder, name)) for folder, _dirs, names in os.walk(path) for name in names)
        return os.path.getsize(path)
    except OSError:
        return 0


def enabled():
    with _lock:
        return _load()["on"]


def turn(on):
    with _lock:
        state = _load()
        state["on"] = bool(on)
        _save(state)


def put(path, record, vault_folder=None):
    """Met le fichier à la corbeille. Lève OSError si c'est impossible : rien n'est alors perdu."""
    with _lock:
        state = _load()
        uid = uuid.uuid4().hex[:12]
        weight = _weight(path)
        name = uid + os.path.splitext(path)[1]
        stored = os.path.join(vault_folder or config.DOCUMENTS_DIR, FOLDER, name)
        try:
            os.makedirs(os.path.dirname(stored), exist_ok=True)
            os.replace(path, stored)
        except OSError:
            if vault_folder:
                raise                       # jamais hors du Coffre
            # Autre disque : la corbeille se met à côté du fichier, sans le recopier.
            stored = os.path.join(os.path.dirname(path), FOLDER, name)
            os.makedirs(os.path.dirname(stored), exist_ok=True)
            os.replace(path, stored)
        item = {"id": uid, "stored": _short(stored), "origin": _short(path), "at": time.time(), "size": weight,
                "vault": bool(vault_folder), "record": record or {}}
        state["items"].insert(0, item)
        try:
            _save(state)
        except OSError:
            os.replace(stored, path)
            raise
        return uid


def items(vault=False):
    """Le contenu, du plus récent au plus ancien. Un fichier effacé en dehors de Cinevo n'y est plus."""
    now, out = time.time(), []
    with _lock:
        for item in _load()["items"]:
            if bool(item.get("vault")) == vault and os.path.exists(_full(item["stored"])):
                out.append({"id": item["id"], "size": int(item.get("size") or 0), "at": item["at"],
                            "title": str((item.get("record") or {}).get("title") or os.path.basename(item["origin"])),
                            "days": min(DAYS, max(1, int((item["at"] + DAYS * 86400 - now) // 86400) + 1))})
    return out


def restore(uid, vault=False):
    """(chemin retrouvé, fiche) ou None. Un nom déjà repris reçoit un numéro : rien n'est écrasé."""
    with _lock:
        state = _load()
        item = next((i for i in state["items"] if i["id"] == uid and bool(i.get("vault")) == vault), None)
        if item is None or not os.path.exists(_full(item["stored"])):
            return None
        wanted = _full(item["origin"])
        stem, extension = os.path.splitext(wanted)
        target, n = wanted, 2
        while os.path.exists(target):
            target, n = f"{stem} ({n}){extension}", n + 1
        os.makedirs(os.path.dirname(target), exist_ok=True)
        os.replace(_full(item["stored"]), target)
        state["items"].remove(item)
        _save(state)
        return target, item.get("record") or {}


def erase(ids=None, vault=False):
    """Efface pour de bon les éléments donnés, ou toute cette corbeille. Rend le nombre d'échecs."""
    failed = 0
    with _lock:
        state, kept = _load(), []
        for item in state["items"]:
            if bool(item.get("vault")) != vault or ids is not None and item["id"] not in ids:
                kept.append(item)
            elif not _erase(_full(item["stored"])):
                kept.append(item)
                failed += 1
        state["items"] = kept
        _save(state)
    return failed


def purge(now=None):
    """Efface ce qui a passé 30 jours. Une horloge reculée ne fait rien effacer."""
    now = time.time() if now is None else now
    with _lock:
        state = _load()
        kept = [i for i in state["items"] if now - i["at"] < DAYS * 86400 or not _erase(_full(i["stored"]))]
        count = len(state["items"]) - len(kept)
        if count:
            state["items"] = kept
            _save(state)
        return count


def purge_later(delay=300):
    """Quelques minutes après l'ouverture : rien au démarrage."""
    def work():
        try:
            purge()
        except OSError:
            pass
    timer = threading.Timer(delay, work)
    timer.daemon = True
    timer.start()
