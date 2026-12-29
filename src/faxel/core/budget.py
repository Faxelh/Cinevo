"""Budget Internet : ce que les téléchargements ont pris ce mois-ci sur une connexion comptée
(données mobiles, partage de connexion, connexion limitée de Windows), et un plafond si on en veut un.

Seuls les téléchargements de Cinevo sont comptés. L'application dit si la connexion est comptée.
"""

import os
import threading
import time

from faxel.core import config

REACHED = "Plafond Internet du mois atteint : la file attend le Wi-Fi ou le mois prochain."

_lock = threading.RLock()
_state = None
_saved = 0.0
_path = None
metered = False
when_reached = None         # appelé dès que le plafond est atteint (la file s'arrête tout de suite)


def _month(now=None):
    return time.strftime("%Y-%m", time.localtime(now))


def _load():
    global _state, _path
    path = os.path.join(config.DATA_DIR, "budget.json") if config.DATA_DIR else None
    if _state is None or path != _path:
        data = config.read_json(path, {}) if path else {}
        data = data if isinstance(data, dict) else {}

        def number(key):
            value = data.get(key)
            return max(0, int(value)) if isinstance(value, (int, float)) and not isinstance(value, bool) else 0
        _state = {"on": data.get("on") is True, "limit": number("limit"), "used": number("used"),
                  "month": str(data.get("month") or ""), "allowed": str(data.get("allowed") or "")}
        _path = path
    month = _month()
    if _state["month"] != month:            # nouveau mois : on repart de zéro
        _state.update(month=month, used=0, allowed="")
    return _state


def _save(force=False):
    global _saved
    now = time.monotonic()
    if not _path or not force and now - _saved < 5:
        return
    _saved = now
    try:
        config.write_json_atomic(_path, _state)
    except OSError:
        pass


def count(size):
    """Octets reçus par un téléchargement."""
    if size > 0 and metered:
        with _lock:
            before = bool(reason())
            _load()["used"] += int(size)
            _save()
            hit = not before and bool(reason())
        if hit and when_reached:
            when_reached()


def flush():
    with _lock:
        if _state is not None:
            _save(force=True)


def reason():
    """Pourquoi la file doit attendre (vide : rien ne l'arrête)."""
    if not metered:
        return ""
    with _lock:
        state = _load()
        if state["on"] and state["limit"] and state["used"] >= state["limit"] and state["allowed"] != state["month"]:
            return REACHED
    return ""


def status():
    with _lock:
        state = _load()
        return {"on": state["on"], "limit": state["limit"], "used": state["used"], "metered": metered,
                "left": max(0, state["limit"] - state["used"]) if state["on"] and state["limit"] else None,
                "allowed": state["allowed"] == state["month"], "reached": bool(reason())}


def update(on=None, limit=None, is_metered=None, allow=None, reset=False):
    """`allow` : continuer malgré le plafond, jusqu'à la fin du mois."""
    global metered
    with _lock:
        state = _load()
        if is_metered is not None:
            metered = bool(is_metered)
        if on is not None:
            state["on"] = bool(on)
        if limit is not None:
            state["limit"] = max(0, int(limit))
            state["allowed"] = ""           # un nouveau plafond s'applique tout de suite
        if allow is not None:
            state["allowed"] = state["month"] if allow else ""
        if reset:
            state["used"] = 0
        if any(value is not None for value in (on, limit, allow)) or reset:
            _save(force=True)
        return status()


def advise(sizes, left):
    """La meilleure qualité qui garde les trois quarts de ce qui reste ; sinon la plus légère qui tient ; sinon rien.
    `sizes` : [(qualité, octets)]."""
    known = [(quality, size) for quality, size in sizes if size > 0]
    if left is None or not known:
        return None
    small = [item for item in known if item[1] <= left / 4]
    if small:
        return max(small, key=lambda item: item[1])[0]
    lightest = min(known, key=lambda item: item[1])
    return lightest[0] if lightest[1] <= left else None
