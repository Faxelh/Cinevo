"""De téléphone à téléphone : envoi de fichiers en Wi-Fi local, avec un code à usage unique montré en QR code.

Le code n'associe pas les appareils et rien n'en est gardé. Tout est chiffré (link.py), et rien n'est envoyé avant que
le destinataire ait vu la liste et accepté. Le Coffre est écarté avant d'arriver ici (bridge.py)."""

import os
import re
import secrets
import shutil
import threading
import time
from urllib.parse import parse_qs, urlsplit

from faxel.core import link, qr

CODE_LIFE = 600
THINK = 180                         # secondes laissées au destinataire pour répondre
PIECE = 1024 * 1024
MANY = 200
SOUNDS = {".m4a", ".mp3", ".aac", ".wav", ".flac", ".ogg", ".opus", ".aif", ".aiff", ".m4b", ".wma"}
PHOTOS = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".heic", ".heif"}
APPS = {".apk", ".apks"}            # applications Android ; « .apks » : une application livrée en plusieurs morceaux
RESERVE = 300 * 1024 * 1024         # place toujours laissée au téléphone


def safe_name(name, allowed):
    """Nom de fichier sans dossier ni piège, ou None si ce n'est ni un son, ni une vidéo, ni une photo."""
    name = re.sub(r'[\x00-\x1f\x7f<>:"/\\|?*]', " ", str(name).replace("\\", "/").rsplit("/", 1)[-1]).strip(" .")
    stem, extension = os.path.splitext(name)
    if extension.lower() not in allowed or not stem.strip(" ."):
        return None
    while len(stem.encode("utf-8")) > 180:
        stem = stem[:-1]
    if re.fullmatch(r"(?i)(con|prn|aux|nul|com\d|lpt\d)", stem.split(".")[0].strip()):
        stem = "_" + stem
    return stem.strip(" .") + extension


class Transfer:
    def __init__(self, item):
        self.link = item
        self._lock = threading.RLock()
        self._sock = None
        self._clear()
        item.transfer = self

    def _clear(self):
        self.phase, self.peer, self.files, self.done, self.failure = "idle", "", [], 0, ""
        self.saved, self.listed, self.skipped = [], False, 0
        self._began = self._ended = None
        self._pace = []                         # [(moment, octets)] des cinq dernières secondes
        self._code, self._accepted = None, False
        self._turn = object()
        self._answer_ready = threading.Event()

    # -- état ------------------------------------------------------------------

    def status(self):
        with self._lock:
            code = self._code
            waiting = self.phase == "waiting" and code is not None
            if waiting and code[1] < time.time():
                self._clear()
                self.phase, self.failure, waiting = "failed", "code", False
            state = {"phase": self.phase, "peer": self.peer, "files": [self._shown(f) for f in self.files],
                     "total": sum(f["size"] for f in self.files), "done": self.done, "failure": self.failure, "count": len(self.saved), "code": "", "qr": [],
                     "skipped": self.skipped, **self._progress()}
        if waiting:
            self.link.listen(force=True)        # rouverte si le téléphone l'avait coupée
            state["code"] = "-".join(code[0][i:i + 4] for i in range(0, 16, 4))
            state["left"] = int(code[1] - time.time())
            state["qr"] = qr.matrix(self._url(code[0]))
        return state

    @staticmethod
    def _shown(file):
        """Ce que l'écran affiche. `path` : chez l'expéditeur seulement, pour la vignette ; il n'est jamais envoyé."""
        name = file.get("name") or file.get("path") or ""
        return {"title": file["title"], "size": file["size"], "audio": os.path.splitext(name)[1].lower() in SOUNDS,
                "photo": os.path.splitext(name)[1].lower() in PHOTOS,
                "app": os.path.splitext(name)[1].lower() in APPS, "path": file.get("path") or ""}

    def _progress(self):
        """Fichier en cours (à partir de 0), octets par seconde, secondes restantes, durée."""
        before = index = 0
        for index, file in enumerate(self.files):
            if self.done < before + file["size"]:
                break
            before += file["size"]
        else:
            index = len(self.files)
        now = time.monotonic()
        speed = 0.0
        if self.phase in ("sending", "receiving") and len(self._pace) > 1:
            (start, first), (_last, latest) = self._pace[0], self._pace[-1]
            speed = (latest - first) / max(0.25, now - start)         # `now` : une panne fait baisser la vitesse affichée
        rest = sum(f["size"] for f in self.files) - self.done
        spent = (self._ended or now) - self._began if self._began else 0
        return {"index": index, "speed": speed, "remaining": rest / speed if speed > 1 else 0, "seconds": spent}

    def _moved(self, size):
        """Appelé sous verrou à chaque morceau."""
        now = time.monotonic()
        self.done += size
        if not self._pace or now - self._pace[-1][0] >= 0.25:
            self._pace.append((now, self.done))
            while len(self._pace) > 2 and now - self._pace[0][0] > 5:
                self._pace.pop(0)

    def _start(self):
        self._began, self._pace = time.monotonic(), [(time.monotonic(), 0)]

    def _url(self, code):
        with self.link._lock:
            server = self.link._server
            port = server.getsockname()[1] if server else self.link.ports[0]
        return f"faxel://recevoir?c={code}&a={link.local_address()}:{port}"

    def cancel(self):
        with self._lock:
            sock, self._sock, waiting = self._sock, None, self._answer_ready
            self._clear()
        waiting.set()                           # un destinataire qui réfléchissait s'arrête aussi
        if sock:
            try:
                sock.shutdown(2)
            except OSError:
                pass
            sock.close()

    def _end(self, turn, phase, failure=""):
        with self._lock:
            if self._turn is turn:
                self.phase, self.failure, self._sock, self._code = phase, failure, None, None
                self._ended = time.monotonic()

    # -- envoyer -----------------------------------------------------------------

    def offer(self, files, asked=0):
        """`files` : [{"path", "title"}]. Montre un code ; rien ne part avant l'accord."""
        self.cancel()
        kept = []
        for file in files[:MANY]:
            try:
                size = os.path.getsize(file["path"])
            except OSError:
                continue
            if size and os.path.isfile(file["path"]):
                kept.append({"path": file["path"], "title": str(file.get("title") or os.path.basename(file["path"]))[:200], "size": size})
        skipped = max(asked, len(files)) - len(kept)
        if not kept:
            with self._lock:
                self.phase, self.failure, self.skipped = "failed", "fichiers", skipped
            return False
        with self._lock:
            self.files, self.phase, self.skipped = kept, "waiting", skipped
            self._code = ("".join(secrets.choice(link.LETTERS) for _ in range(16)), time.time() + CODE_LIFE)
            turn = self._turn
        if self.link.listen(force=True):
            return True
        self._end(turn, "failed", "réseau")
        return False

    def answer(self, sock, fresh):
        """Quelqu'un se présente avec le code (appelé par link.py)."""
        with self._lock:
            code = self._code
        if not code or code[1] < time.time():
            raise link.LinkError("aucun envoi")
        channel = link.Channel(sock, link.Link._code_key(code[0]), fresh, server=True)
        hello = channel.receive()                       # un mauvais code est refusé ici
        with self._lock:
            if self._code != code:
                raise link.LinkError("code déjà utilisé")
            self._code = None                           # une seule fois
            self._sock, turn, files = sock, self._turn, list(self.files)
            self.peer, self.phase = str(hello.get("name") or "?")[:40], "asked"
        try:
            channel.send({"name": self.link.name, "files": [{"name": os.path.basename(f["path"]), "title": f["title"], "size": f["size"]} for f in files]})
            sock.settimeout(THINK + 10)
            reply = channel.receive()
            if reply.get("accept") is not True:
                return self._end(turn, *(("failed", "apps") if reply.get("why") == "apps" else ("refused",)))
            with self._lock:
                if self._turn is not turn:
                    return None
                self.phase = "sending"
                self._start()
            sock.settimeout(20)
            for file in files:
                left = file["size"]
                with open(file["path"], "rb") as handle:
                    while left:
                        piece = handle.read(min(PIECE, left))
                        if not piece:
                            raise link.LinkError("fichier changé")
                        channel.send_bytes(piece)
                        left -= len(piece)
                        with self._lock:
                            if self._turn is not turn:
                                return None
                            self._moved(len(piece))
            sock.settimeout(60)
            received = channel.receive().get("ok") is True
            self._end(turn, "done" if received else "failed", "" if received else "coupé")
        except (OSError, link.LinkError, ValueError):
            self._end(turn, "failed", "coupé")
        return None

    # -- recevoir -------------------------------------------------------------------

    def receive(self, text, folder, allowed, photos=None, apps=None):
        """`text` : lien du QR code, ou code tapé. Demande la liste ; la suite dépend de reply().
        `photos`, `apps` : dossiers des photos et des applications, à part de la bibliothèque."""
        address, code = None, str(text)
        if "://" in code:
            values = parse_qs(urlsplit(code).query)
            code = (values.get("c") or [""])[0]
            host, _, port = (values.get("a") or [""])[0].rpartition(":")
            if link.is_local(host) and port.isdigit() and int(port) in self.link.ports:
                address = (host, int(port))
        code = link.clean_code(code)
        self.cancel()
        with self._lock:
            if len(code) != 16:
                self.phase, self.failure = "failed", "code"
                return
            self.phase, turn = "looking", self._turn
        threading.Thread(target=self._fetch, args=(turn, code, address, folder, allowed, photos or folder, apps or folder), daemon=True, name="cinevo-reception").start()

    def reply(self, accept):
        with self._lock:
            if self.phase == "asking":
                self._accepted = bool(accept)
                self.phase = "receiving" if accept else "idle"
                self._answer_ready.set()

    def _fetch(self, turn, code, address, folder, allowed, photos, apps):
        key = link.Link._code_key(code)

        def greet(sock, fresh, _address, _port):
            channel = link.Channel(sock, key, fresh, server=False)
            channel.send({"name": self.link.name})
            return sock, channel, channel.receive()
        found = None
        targets = [address] if address else []
        for attempt in (targets, None):                 # l'adresse du QR code d'abord, sinon tout le Wi-Fi
            for target in (self.link.scan() if attempt is None else attempt):
                try:
                    found = self.link._dial(*target, b"T", greet, keep=True)
                    break
                except (OSError, link.LinkError, ValueError):
                    continue
            if found:
                break
        if not found:
            return self._end(turn, "failed", "introuvable")
        sock, channel, hello = found
        with sock:
            try:
                if not allowed & APPS and self._has_apps(hello):        # un iPhone n'en fait rien : il le dit tout de suite
                    channel.send({"accept": False, "why": "apps"})
                    return self._end(turn, "failed", "apps")
                files = self._listed(hello, allowed)
                with self._lock:
                    if self._turn is not turn:
                        return None
                    self._sock, self.files, self.peer, self.phase = sock, files, str(hello.get("name") or "?")[:40], "asking"
                    ready = self._answer_ready
                answered = ready.wait(THINK)
                with self._lock:
                    if self._turn is not turn:
                        return None
                    accepted = answered and self._accepted
                if not accepted:
                    channel.send({"accept": False})
                    return self._end(turn, "idle" if answered else "failed", "" if answered else "délai")
                if shutil.disk_usage(folder).free < sum(f["size"] for f in files) + RESERVE:
                    channel.send({"accept": False})
                    return self._end(turn, "failed", "place")
                channel.send({"accept": True})
                with self._lock:
                    self._start()
                sock.settimeout(20)
                for file in files:
                    kind = os.path.splitext(file["name"])[1].lower()
                    self._write(turn, channel, file, photos if kind in PHOTOS else apps if kind in APPS else folder)
                channel.send({"ok": True})
                self._end(turn, "done")
            except (OSError, link.LinkError, ValueError):
                self._end(turn, "failed", "coupé")
        return None

    @staticmethod
    def _has_apps(hello):
        files = hello.get("files")
        return isinstance(files, list) and any(isinstance(f, dict) and safe_name(f.get("name"), APPS) for f in files[:MANY])

    @staticmethod
    def _listed(hello, allowed):
        files = hello.get("files")
        if not isinstance(files, list) or not 0 < len(files) <= MANY:
            raise link.LinkError("liste refusée")
        out = []
        for file in files:
            name = safe_name(file.get("name"), allowed) if isinstance(file, dict) else None
            size = file.get("size") if name else None
            if not name or not isinstance(size, int) or isinstance(size, bool) or not 0 < size < 1 << 42:
                raise link.LinkError("liste refusée")
            out.append({"name": name, "title": str(file.get("title") or name)[:200], "size": size})
        return out

    def _write(self, turn, channel, file, folder):
        os.makedirs(folder, exist_ok=True)
        temp = os.path.join(folder, f".recu-{secrets.token_hex(6)}.part")
        try:
            left = file["size"]
            with open(temp, "wb") as handle:
                while left:
                    piece = channel.receive_bytes()
                    if not piece or len(piece) > left:
                        raise link.LinkError("taille fausse")
                    handle.write(piece)
                    left -= len(piece)
                    with self._lock:
                        if self._turn is not turn:
                            raise link.LinkError("arrêté")
                        self._moved(len(piece))
            stem, extension = os.path.splitext(os.path.join(folder, file["name"]))
            target, n = stem + extension, 2
            while os.path.exists(target):
                target, n = f"{stem} ({n}){extension}", n + 1
            os.replace(temp, target)
            with self._lock:
                self.saved.append(target)
        finally:
            if os.path.exists(temp):
                try:
                    os.remove(temp)
                except OSError:
                    pass
