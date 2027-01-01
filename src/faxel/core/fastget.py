"""Téléchargement à plusieurs connexions : le fichier est demandé par morceaux, tous écrits à leur place.

Un serveur donne souvent une vitesse limitée à chaque connexion ; quatre à la fois vont bien plus vite qu'une. Un site
qui n'accepte pas les morceaux est laissé au téléchargement habituel (fetch renvoie False). Une pause garde les
morceaux déjà reçus."""

import json
import logging
import os
import re
import threading
import time

log = logging.getLogger("faxel.fastget")

SEGMENT = 8 * 1024 * 1024       # sous les 10 Mo au-delà desquels YouTube ralentit une demande
SMALL = 6 * 1024 * 1024         # en dessous, une seule connexion suffit
PIECE = 256 * 1024
TRIES = 4


class Unfit(Exception):
    """Ce serveur ne convient pas : téléchargement habituel."""


def _notes(path):
    return path + ".morceaux"


def _resume(path, total):
    """Morceaux déjà reçus avant une pause, si le fichier est bien le même."""
    try:
        with open(_notes(path), encoding="utf-8") as handle:
            notes = json.load(handle)
        if notes["total"] == total and notes["segment"] == SEGMENT and os.path.getsize(path) == total:
            return set(notes["done"])
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return set()


def _total(response):
    found = re.match(r"bytes (\d+)-\d+/(\d+)$", str(response.headers.get("Content-Range") or "").strip())
    if getattr(response, "status", None) != 206 or not found:
        raise Unfit("pas de morceaux")
    return int(found.group(1)), int(found.group(2))


def fetch(get, path, stop, on_bytes, connections=4):
    """`get(début, fin)` : réponse HTTP d'un morceau. `on_bytes(reçus, total, nouveaux)` à chaque bloc.
    True : fichier complet dans `path`. False : à faire autrement. Une erreur de réseau durable est levée."""
    part = path + ".rapide"
    try:
        first = get(0, SEGMENT - 1)
    except Exception as error:  # noqa: BLE001 — le chemin habituel dira mieux pourquoi
        log.info("Morceaux refusés : %s", error)
        return False
    try:
        start, total = _total(first)
        if start != 0 or total < SMALL:
            raise Unfit("petit fichier")
    except Unfit as reason:
        log.info("Une seule connexion : %s", reason)
        first.close()
        return False

    count = (total + SEGMENT - 1) // SEGMENT
    done = _resume(part, total)
    if not done:
        with open(part, "wb") as handle:
            handle.truncate(total)
    lock = threading.Lock()
    state = {"received": sum(min(SEGMENT, total - i * SEGMENT) for i in done), "error": None, "workers": 0, "tries": {}}
    waiting = [i for i in range(count) if i not in done]
    over = threading.Event()

    def note():
        temp = _notes(part) + ".tmp"
        with open(temp, "w", encoding="utf-8") as handle:
            json.dump({"total": total, "segment": SEGMENT, "done": sorted(done)}, handle)
        os.replace(temp, _notes(part))

    def one(index, response=None):
        begin, end = index * SEGMENT, min(total, (index + 1) * SEGMENT) - 1
        got = 0
        try:
            response = response or get(begin, end)
            at, size = _total(response)
            if at != begin or size != total:
                raise OSError("mauvais morceau")
            with open(part, "r+b") as handle:
                handle.seek(begin)
                while got <= end - begin:
                    if over.is_set() or stop():
                        over.set()
                        return False
                    block = response.read(min(PIECE, end - begin + 1 - got))
                    if not block:
                        raise OSError("connexion coupée")
                    handle.write(block)
                    got += len(block)
                    with lock:
                        state["received"] += len(block)
                        received = state["received"]
                    on_bytes(received, total, len(block))
        except BaseException:
            with lock:
                state["received"] -= got
            raise
        finally:
            if response is not None:
                response.close()
        with lock:
            done.add(index)
            note()
        return True

    def work(index=None, response=None):
        try:
            while not over.is_set():
                if index is None:
                    with lock:
                        if not waiting:
                            return
                        index = waiting.pop(0)
                try:
                    if not one(index, response):
                        return
                    index = response = None
                except Exception as error:  # noqa: BLE001 — morceau à refaire
                    with lock:
                        tries = state["tries"][index] = state["tries"].get(index, 0) + 1
                        waiting.insert(0, index)
                        alone = state["workers"] == 1
                        if tries >= TRIES:
                            state["error"] = error
                            over.set()
                            return
                    log.info("Morceau %d à refaire (%s)", index, error)
                    index = response = None
                    if not alone:
                        return                      # le serveur accepte peut-être moins de connexions : une de moins
                    over.wait(min(8, 2 ** tries))
        except Exception as error:  # noqa: BLE001 — réaction de l'application (arrêt, budget)
            state["error"] = error
            over.set()
        finally:
            with lock:
                state["workers"] -= 1

    jobs = []
    if 0 in done:
        first.close()
        jobs.append((None, None))
    else:
        waiting.remove(0)
        jobs.append((0, first))
    jobs += [(None, None)] * (min(connections, len(waiting) + 1) - 1)
    state["workers"] = len(jobs)
    threads = [threading.Thread(target=work, args=job, daemon=True, name="faxel-morceau") for job in jobs]
    for thread in threads:
        thread.start()
    try:
        for thread in threads:
            while thread.is_alive():
                thread.join(0.2)
                if stop():
                    over.set()
    except BaseException:
        over.set()
        for thread in threads:
            thread.join(5)
        raise
    if len(done) == count:
        os.replace(part, path)
        forget(path)
        return True
    if state["error"] is not None:
        raise state["error"]
    return False


def forget(path):
    for rest in (path + ".rapide", _notes(path + ".rapide")):
        try:
            os.remove(rest)
        except OSError:
            pass


class Speed:
    """Vitesse des dernières secondes."""

    def __init__(self):
        self._marks = []

    def of(self, received):
        now = time.monotonic()
        marks = self._marks
        if not marks or now - marks[-1][0] >= 0.3:
            marks.append((now, received))
            while len(marks) > 2 and now - marks[0][0] > 6:
                marks.pop(0)
        began, before = marks[0]
        return (received - before) / (now - began) if now - began > 0.5 else None
