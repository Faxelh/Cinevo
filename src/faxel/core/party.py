"""Séance à deux : la même vidéo, au même instant, sur deux appareils du même Wi-Fi.

Un code à usage unique ouvre la séance ; il n'associe pas les appareils et rien n'en est gardé. Seuls les ordres de
lecture circulent (lecture, pause, position), chiffrés : ni image, ni son, ni nom de fichier (une empreinte dit
seulement si les deux regardent bien la même vidéo).

L'application appelle tick() deux fois par seconde avec ce que fait son lecteur ; tick() répond ce qu'il doit faire.
"""

import hashlib
import secrets
import threading
import time

from faxel.core import link

CODE_LIFE = 600
SILENCE = 12            # secondes sans nouvelle : l'autre est parti
DRIFT = 0.6             # décalage corrigé
JUMP = 4.0              # au-delà, c'est quelqu'un qui a avancé ou reculé
SETTLE = 1.5            # temps laissé au lecteur pour obéir


class Party:
    def __init__(self, item):
        self.link = item                    # link.Link : écoute et recherche sur le réseau
        self._lock = threading.RLock()
        self._code = None
        self._channel = None
        self._seed = b""
        self._heard = 0.0
        self.host = False
        self.ended = False
        self._state = None                  # {"rev", "playing", "position", "at"}
        self._order = None                  # rev de l'état que le lecteur doit prendre
        self._quiet = 0.0
        self._corrected = 0.0
        self._mine = self._theirs = ""
        self._write = threading.Lock()
        item.party = self

    # -- ouvrir, rejoindre, quitter ------------------------------------------------

    def open(self):
        self.leave()
        with self._lock:
            self.host, self.ended = True, False
            self._code = ("".join(secrets.choice(link.LETTERS) for _ in range(16)), time.time() + CODE_LIFE)
        return self.link.listen(force=True)

    def join(self, code):
        code = link.clean_code(code)
        if len(code) != 16:
            raise link.LinkError("code")
        self.leave()
        key = link.Link._code_key(code)

        def ask(sock, fresh, _address, _port):
            channel = link.Channel(sock, key, fresh, server=False)
            channel.send({"hello": 1})
            if channel.receive().get("hello") != 1:
                raise link.LinkError("refusé")
            return channel, fresh
        for address, port in self.link.scan():
            try:
                channel, fresh = self.link._dial(address, port, b"S", ask, keep=True)
            except (OSError, link.LinkError, ValueError):
                continue
            with self._lock:
                self.host, self.ended = False, False
            self._begin(channel, fresh)
            threading.Thread(target=self._hear, args=(channel,), daemon=True, name="cinevo-seance").start()
            return True
        raise link.LinkError("introuvable")

    def answer(self, sock, fresh):
        """Quelqu'un se présente avec le code (appelé par link.py)."""
        with self._lock:
            code = self._code
        if not code or code[1] < time.time():
            raise link.LinkError("aucune séance")
        channel = link.Channel(sock, link.Link._code_key(code[0]), fresh, server=True)
        channel.receive()                               # un mauvais code est refusé ici
        with self._lock:
            if self._code != code:
                raise link.LinkError("code déjà utilisé")
            self._code = None                           # une seule fois
        channel.send({"hello": 1})
        self._begin(channel, fresh)
        self._hear(channel)

    def _begin(self, channel, fresh):
        with self._lock:
            channel.sock.settimeout(SILENCE)
            self._channel, self._seed, self._heard = channel, fresh, time.monotonic()
            self._state = self._order = None
            self._mine = self._theirs = ""

    def leave(self):
        with self._lock:
            channel, self._channel, self._code = self._channel, None, None
            self._state = self._order = None
        if channel:
            self._say(channel, {"bye": 1})
            try:
                channel.sock.close()
            except OSError:
                pass

    # -- conversation ----------------------------------------------------------------

    def _say(self, channel, message):
        try:
            with self._write:
                channel.send(message)
        except (OSError, ValueError):
            self._lost(channel)

    def _lost(self, channel):
        with self._lock:
            if self._channel is channel:
                self._channel, self.ended = None, True

    def _hear(self, channel):
        try:
            while self._channel is channel:
                message = channel.receive()
                self._heard = time.monotonic()
                if message.get("bye"):
                    break
                self._take(message)
        except (OSError, link.LinkError, ValueError, TypeError):
            pass
        self._lost(channel)
        try:
            channel.sock.close()
        except OSError:
            pass

    def _take(self, message):
        with self._lock:
            self._theirs = str(message.get("video") or "")[:32]
            state = message.get("state")
            if not isinstance(state, dict):
                return
            rev, position, age = int(state["rev"]), float(state["position"]), float(state["age"])
            if not (0 <= position < 1e6 and 0 <= age < 1e6 and 0 < rev < 1e9):
                return
            known = self._state["rev"] if self._state else 0
            # À égalité (les deux ont touché en même temps), celui qui a ouvert la séance l'emporte.
            if rev > known or rev == known and not self.host and state.get("by") == "host" and self._state["by"] != "host":
                self._state = {"rev": rev, "playing": state.get("playing") is True, "position": position,
                               "at": time.monotonic() - age, "by": "host" if state.get("by") == "host" else "guest"}
                self._order = rev

    # -- lecteur ----------------------------------------------------------------------

    def _target(self, now):
        state = self._state
        return state["position"] + (now - state["at"] if state["playing"] else 0)

    def _decide(self, playing, position, now):
        self._state = {"rev": (self._state["rev"] if self._state else 0) + 1, "playing": playing, "position": position, "at": now,
                       "by": "host" if self.host else "guest"}
        self._order = None

    def tick(self, name, duration, playing, position):
        """Ce que fait le lecteur → ce qu'il doit faire : None, ou {"playing", "position"}."""
        now = time.monotonic()
        with self._lock:
            channel = self._channel
            if not channel:
                return None
            self._mine = hashlib.sha256(self._seed + f"{link.video_key(name)}|{round(duration / 5)}".encode()).hexdigest()[:32] if name else ""
            order = None
            if self._same():
                order = self._follow(playing, position, duration, now)
            message = {"video": self._mine}
            if self._state and self._same():
                message["state"] = {**{k: self._state[k] for k in ("rev", "playing", "position", "by")}, "age": now - self._state["at"]}
        self._say(channel, message)
        return order

    def _follow(self, playing, position, duration, now):
        if self._state is None:
            if self.host:                               # la séance part de là où en est celui qui l'ouvre
                self._decide(playing, position, now)
            return None
        target = self._target(now)
        if duration:
            target = min(target, max(0.0, duration - 0.5))
        if self._order is not None:                     # un ordre vient d'arriver
            self._order, self._quiet = None, now + SETTLE
            return {"playing": self._state["playing"], "position": round(target, 2)}
        if now < self._quiet:
            return None
        gap = position - target
        if playing != self._state["playing"] or abs(gap) > JUMP:
            self._decide(playing, position, now)        # quelqu'un a touché ce lecteur
        elif playing and abs(gap) > DRIFT and now - self._corrected > 8:
            self._corrected, self._quiet = now, now + SETTLE
            return {"playing": True, "position": round(target + 0.15, 2)}
        return None

    def _same(self):
        return bool(self._mine) and self._mine == self._theirs

    def status(self):
        with self._lock:
            code = self._code if self._code and self._code[1] > time.time() else None
            together = self._channel is not None
            return {"together": together, "same": together and self._same(), "waiting": together and not self._theirs, "ended": self.ended,
                    "code": "-".join(code[0][i:i + 4] for i in range(0, 16, 4)) if code else ""}
