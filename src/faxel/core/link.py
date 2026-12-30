"""Lien entre appareils associés, en Wi-Fi local : aucun serveur sur Internet.

Association : un appareil montre un code de 16 signes (80 bits, 5 minutes, une seule fois), l'autre le tape. Le code
ne circule jamais ; il sert à chiffrer l'échange où naît la clé que les deux appareils gardent.
Ensuite, chaque connexion a sa propre clé (tirée de la clé gardée et de deux nombres neufs) : un échange enregistré
ne peut pas être rejoué. Chiffrement : SHAKE-256 en flux, puis HMAC-SHA-256 (chiffrer puis signer), de la bibliothèque
standard de Python, la même sur iPhone, Android et Windows.
"""

import concurrent.futures
import hashlib
import hmac
import ipaddress
import json
import logging
import os
import re
import secrets
import socket
import struct
import threading
import time
import unicodedata

log = logging.getLogger("faxel.link")

PORTS = (47615, 47616, 47617)
MAGIC = b"CNV1"
LETTERS = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"      # 32 signes, sans 0/O ni 1/I
CODE_LIFE = 300
MAX_MESSAGE = 4 * 1024 * 1024
MARKS = 400


class LinkError(Exception):
    pass


# ----------------------------------------------------------------------
# Chiffrement
# ----------------------------------------------------------------------

def derive(secret, salt, purpose):
    """HKDF-SHA-256 (RFC 5869), 32 octets."""
    head = hmac.new(salt, secret, hashlib.sha256).digest()
    return hmac.new(head, purpose.encode() + b"\x01", hashlib.sha256).digest()


def _xor(data, stream):
    size = len(data)
    return (int.from_bytes(data, "little") ^ int.from_bytes(stream, "little")).to_bytes(size, "little")


class Box:
    """Un sens de la conversation : messages numérotés, chiffrés puis signés."""

    def __init__(self, key, purpose):
        self.cipher = derive(key, b"cinevo", purpose + " chiffrer")
        self.sign = derive(key, b"cinevo", purpose + " signer")
        self.count = 0

    def _stream(self, size):
        return hashlib.shake_256(self.cipher + struct.pack(">Q", self.count)).digest(size)

    def _tag(self, body):
        return hmac.new(self.sign, struct.pack(">Q", self.count) + body, hashlib.sha256).digest()

    def seal(self, data):
        body = _xor(data, self._stream(len(data)))
        tag = self._tag(body)
        self.count += 1
        return body + tag

    def open(self, sealed):
        body, tag = sealed[:-32], sealed[-32:]
        if len(sealed) < 32 or not hmac.compare_digest(tag, self._tag(body)):
            raise LinkError("message refusé")
        data = _xor(body, self._stream(len(body)))
        self.count += 1
        return data


class Channel:
    """Conversation chiffrée sur une connexion déjà ouverte."""

    def __init__(self, sock, key, fresh, server):
        session = derive(key, fresh, "session")
        first, second = Box(session, "appelant"), Box(session, "appelé")
        self.sock = sock
        self.out, self.into = (second, first) if server else (first, second)

    def send_bytes(self, data):
        sealed = self.out.seal(data)
        self.sock.sendall(struct.pack(">I", len(sealed)) + sealed)

    def receive_bytes(self):
        size = struct.unpack(">I", read(self.sock, 4))[0]
        if not 32 <= size <= MAX_MESSAGE + 32:
            raise LinkError("message trop long")
        return self.into.open(read(self.sock, size))

    def send(self, value):
        self.send_bytes(json.dumps(value, ensure_ascii=False).encode("utf-8", "replace"))

    def receive(self):
        try:
            value = json.loads(self.receive_bytes())
        except ValueError as error:
            raise LinkError("message illisible") from error
        if not isinstance(value, dict):
            raise LinkError("message illisible")
        return value


def read(sock, size):
    parts, left = [], size
    while left:
        part = sock.recv(min(left, 262_144))
        if not part:
            raise LinkError("connexion coupée")
        parts.append(part)
        left -= len(part)
    return b"".join(parts)


# ----------------------------------------------------------------------
# Réseau local
# ----------------------------------------------------------------------

def local_address():
    """Adresse sur le réseau de la maison (aucun paquet n'est envoyé)."""
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        probe.connect(("192.0.2.1", 9))
        return probe.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        probe.close()


def is_local(address):
    try:
        ip = ipaddress.ip_address(address.split("%")[0])
    except ValueError:
        return False
    return ip.is_loopback or ip.is_private or ip.is_link_local


def neighbours(address):
    """Les adresses du même réseau (les 254 voisines)."""
    if not is_local(address) or address.startswith("127."):
        return ["127.0.0.1"]
    head = address.rsplit(".", 1)[0]
    return [f"{head}.{n}" for n in range(1, 255) if f"{head}.{n}" != address]


# ----------------------------------------------------------------------
# Reconnaître la même vidéo sur deux appareils
# ----------------------------------------------------------------------

def video_key(name):
    """Nom de fichier sans extension, accents, qualité ni numéro de copie."""
    stem = os.path.splitext(os.path.basename(str(name).replace("\\", "/")))[0]
    text = unicodedata.normalize("NFKD", stem)
    text = "".join(c for c in text if not unicodedata.combining(c)).casefold()
    text = re.sub(r"[\[(]?\b\d{3,4}p\b[\])]?", " ", text)
    text = re.sub(r"\(\d{1,2}\)\s*$", " ", text)
    return " ".join(re.sub(r"[\W_]+", " ", text).split())


def same_length(a, b):
    """Durées proches ; une durée inconnue ne dit rien."""
    return not a or not b or abs(a - b) <= 3


def clean_code(text):
    return "".join(c for c in str(text).upper() if c in LETTERS)


# ----------------------------------------------------------------------

class Link:
    def __init__(self, folder, name="Cinevo", ports=PORTS):
        self.path = os.path.join(folder, "appareils.json")
        self.marks_path = os.path.join(folder, "reprises.json")
        self.ports = ports
        self._lock = threading.RLock()
        self._server = None
        self._code = None                   # (code, heure de fin)
        self._last_scan = 0.0
        self.last_sync = 0.0
        self.party = None                   # « Séance à deux » en cours (party.py)
        self.transfer = None                # envoi « De téléphone à téléphone » (transfer.py)
        self.handlers = {"sync": self._on_sync}
        data = self._read(self.path)
        self.on = data.get("on") is True
        self.id = data.get("id") if isinstance(data.get("id"), str) and re.fullmatch(r"[0-9a-f]{32}", data["id"]) else secrets.token_hex(16)
        self.name = str(data.get("name") or name)[:40]
        self.peers = {key: peer for key, peer in (data.get("peers") or {}).items()
                      if isinstance(peer, dict) and isinstance(peer.get("key"), str)} if isinstance(data.get("peers"), dict) else {}
        marks = self._read(self.marks_path).get("marks")
        self.marks = {key: mark for key, mark in marks.items() if isinstance(mark, dict)} if isinstance(marks, dict) else {}

    @staticmethod
    def _read(path):
        from faxel.core import config
        data = config.read_json(path, {})
        return data if isinstance(data, dict) else {}

    def _save(self):
        from faxel.core import config
        config.write_json_atomic(self.path, {"on": self.on, "id": self.id, "name": self.name, "peers": self.peers})

    # -- état ---------------------------------------------------------------

    def status(self):
        with self._lock:
            code = self._code if self._code and self._code[1] > time.time() else None
            return {"on": self.on, "name": self.name, "listening": self._server is not None, "last_sync": self.last_sync,
                    "code": "-".join(code[0][i:i + 4] for i in range(0, 16, 4)) if code else "",
                    "code_left": int(code[1] - time.time()) if code else 0,
                    "peers": [{"id": key, "name": peer.get("name") or "?", "seen": peer.get("seen") or 0} for key, peer in self.peers.items()]}

    def configure(self, on=None, name=None):
        with self._lock:
            if on is not None:
                self.on = bool(on)
            if name and str(name).strip():
                self.name = str(name).strip()[:40]
            self._save()
            if not self.on:
                self._code = None
        if not self.on:
            self.stop()

    def forget(self, peer):
        with self._lock:
            self.peers.pop(peer, None)
            self._save()

    # -- écoute ---------------------------------------------------------------

    def listen(self, force=False):
        """Attend les autres appareils. Seulement si la fonction est allumée (ou pour une séance à deux)."""
        with self._lock:
            if self._server or not (self.on or force):
                return self._server is not None
            for port in self.ports:
                server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                try:
                    if os.name != "nt":
                        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                    server.bind(("0.0.0.0", port))
                    server.listen(8)
                except OSError:
                    server.close()
                    continue
                self._server = server
                threading.Thread(target=self._accept, args=(server,), daemon=True, name="cinevo-lien").start()
                return True
        return False

    def stop(self):
        with self._lock:
            server, self._server = self._server, None
        if server:
            try:
                server.shutdown(socket.SHUT_RDWR)       # réveille accept() sur Linux et iOS
            except OSError:
                pass
            server.close()

    def _accept(self, server):
        slots = threading.BoundedSemaphore(8)
        while True:
            try:
                sock, address = server.accept()
            except OSError:
                with self._lock:
                    if self._server is server:          # l'iPhone a coupé l'écoute : elle sera rouverte
                        self._server = None
                return
            if not is_local(address[0]) or not slots.acquire(blocking=False):
                sock.close()
                continue

            def serve(sock=sock, address=address):
                try:
                    with sock:
                        self._answer(sock, address[0])
                except (OSError, LinkError, ValueError, struct.error):
                    pass
                except Exception:  # noqa: BLE001
                    log.exception("Lien")
                finally:
                    slots.release()
            threading.Thread(target=serve, daemon=True, name="cinevo-lien-appel").start()

    def _answer(self, sock, address):
        sock.settimeout(10)
        challenge = secrets.token_bytes(16)
        sock.sendall(MAGIC + challenge)
        head = read(sock, 33)                           # « A »ssocier, « P »arler, « S »éance ou « T »ransfert, numéro de l'appareil, nombre neuf
        kind, who, fresh = head[:1], head[1:17].hex(), head[17:]
        if kind == b"A":
            self._answer_pairing(sock, challenge + fresh, address)
        elif kind == b"S":
            if self.party is None:
                raise LinkError("aucune séance")
            self.party.answer(sock, challenge + fresh)
        elif kind == b"T":
            if self.transfer is None:
                raise LinkError("aucun envoi")
            self.transfer.answer(sock, challenge + fresh)
        elif kind == b"P":
            with self._lock:
                peer = self.peers.get(who)
            if not peer or not self.on:
                raise LinkError("appareil inconnu")
            channel = Channel(sock, bytes.fromhex(peer["key"]), challenge + fresh, server=True)
            request = channel.receive()
            handler = self.handlers.get(request.get("do"))
            if handler is None:
                raise LinkError("demande inconnue")
            self._seen(who, address)
            reply = handler(who, request, channel)
            if reply is not None:
                channel.send(reply)

    def _seen(self, who, address, port=None):
        with self._lock:
            peer = self.peers.get(who)
            if not peer:
                return
            changed = peer.get("address") != address or time.time() - (peer.get("seen") or 0) > 60
            peer["address"], peer["seen"] = address, int(time.time())
            if port:
                changed = changed or peer.get("port") != port
                peer["port"] = port
            if changed:
                self._save()

    # -- association ------------------------------------------------------------

    def show_code(self):
        with self._lock:
            self._code = ("".join(secrets.choice(LETTERS) for _ in range(16)), time.time() + CODE_LIFE)
        return self.listen()

    def hide_code(self):
        with self._lock:
            self._code = None

    @staticmethod
    def _code_key(code):
        return hashlib.pbkdf2_hmac("sha256", code.encode(), b"cinevo association", 20_000)

    def _keep(self, who, name, key, address, port=None):
        with self._lock:
            self.peers[who] = {"name": str(name)[:40], "key": key.hex(), "address": address, "port": port, "seen": int(time.time())}
            self._save()

    def _answer_pairing(self, sock, fresh, address):
        with self._lock:
            code = self._code
        if not code or code[1] < time.time():
            raise LinkError("aucune association en cours")
        key = self._code_key(code[0])
        channel = Channel(sock, key, fresh, server=True)
        hello = channel.receive()                       # un mauvais code est refusé ici
        with self._lock:
            if self._code != code:
                raise LinkError("code déjà utilisé")
            self._code = None                           # une seule fois
        mine = secrets.token_bytes(32)
        channel.send({"id": self.id, "name": self.name, "part": mine.hex()})
        self._keep(self._ident(hello), hello.get("name"), derive(key + bytes.fromhex(hello["part"]) + mine, b"cinevo", "association"), address)

    @staticmethod
    def _ident(message):
        who = message.get("id")
        if not isinstance(who, str) or not re.fullmatch(r"[0-9a-f]{32}", who) or not re.fullmatch(r"[0-9a-f]{64}", str(message.get("part"))):
            raise LinkError("association refusée")
        return who

    def join(self, code):
        """Cherche l'appareil qui montre ce code, et s'associe. Renvoie son nom, ou lève LinkError."""
        code = clean_code(code)
        if len(code) != 16:
            raise LinkError("code")
        key, mine = self._code_key(code), secrets.token_bytes(32)

        def ask(sock, fresh, address, port):
            channel = Channel(sock, key, fresh, server=False)
            channel.send({"id": self.id, "name": self.name, "part": mine.hex()})
            hello = channel.receive()
            who = self._ident(hello)
            self._keep(who, hello.get("name"), derive(key + mine + bytes.fromhex(hello["part"]), b"cinevo", "association"), address, port)
            return hello.get("name") or "?"
        for address, port in self.scan():
            try:
                name = self._dial(address, port, b"A", ask)
            except (OSError, LinkError, ValueError):
                continue
            self.configure(on=True)
            return name
        raise LinkError("introuvable")

    # -- appel --------------------------------------------------------------------

    def _dial(self, address, port, kind, work, timeout=6, keep=False):
        """`keep` : la connexion reste ouverte après `work` (séance à deux)."""
        sock = socket.create_connection((address, port), timeout=1.5)
        done = False
        try:
            sock.settimeout(timeout)
            head = read(sock, 20)
            if head[:4] != MAGIC:
                raise LinkError("autre programme")
            fresh = secrets.token_bytes(16)
            sock.sendall(kind + bytes.fromhex(self.id) + fresh)
            result = work(sock, head[4:] + fresh, address, port)
            done = keep
            return result
        finally:
            if not done:
                sock.close()

    def scan(self):
        """Appareils Cinevo à l'écoute sur ce réseau : [(adresse, port)]."""
        def knock(target):
            try:
                with socket.create_connection(target, timeout=0.6) as sock:
                    sock.settimeout(1)
                    return target if read(sock, 4) == MAGIC else None
            except (OSError, LinkError):
                return None
        with self._lock:
            mine = self._server.getsockname()[1] if self._server else None
        targets = [(address, port) for port in self.ports for address in neighbours(local_address())
                   if not (address == "127.0.0.1" and port == mine)]
        with concurrent.futures.ThreadPoolExecutor(max_workers=64) as pool:
            return [found for found in pool.map(knock, targets) if found]

    def call(self, who, request, work=None, timeout=6):
        """Parle à un appareil associé : à sa dernière adresse, sinon on le cherche (au plus toutes les 5 minutes)."""
        with self._lock:
            peer = dict(self.peers.get(who) or {})
        if not peer:
            raise LinkError("appareil inconnu")

        def ask(sock, fresh, address, port):
            channel = Channel(sock, bytes.fromhex(peer["key"]), fresh, server=False)
            channel.send(request)
            reply = work(channel) if work else channel.receive()
            self._seen(who, address, port)
            return reply
        known = [(peer["address"], port) for port in dict.fromkeys([peer.get("port"), *self.ports]) if port] if peer.get("address") else []
        for target in known:
            try:
                return self._dial(*target, b"P", ask, timeout)
            except (OSError, LinkError, ValueError):
                continue
        if time.monotonic() - self._last_scan > 300 or not self._last_scan:
            self._last_scan = time.monotonic()
            for target in self.scan():
                if target not in known:
                    try:
                        return self._dial(*target, b"P", ask, timeout)
                    except (OSError, LinkError, ValueError):
                        continue
        raise LinkError("absent")

    # -- reprises -------------------------------------------------------------------

    def mark(self, name, position, duration, audio="", subtitles="", now=None):
        """Où en est cette vidéo sur cet appareil. Position nulle : terminée, ou revenue au début."""
        key = video_key(name)
        if not key or not self.on:
            return
        with self._lock:
            self._merge({key: {"position": round(float(position), 1), "duration": round(float(duration or 0), 1), "date": now or time.time(),
                               "audio": str(audio or "")[:20], "subtitles": str(subtitles or "")[:20], "from": self.id}})
            self._save_marks()

    def newer(self, name, duration, since):
        """Un autre appareil est-il allé ailleurs depuis `since` (secondes) ? {position, from, audio, subtitles} ou None."""
        with self._lock:
            mark = self.marks.get(video_key(name)) if self.on else None
            if not mark or mark.get("from") == self.id or mark["date"] <= (since or 0) or not same_length(mark["duration"], duration):
                return None
            peer = self.peers.get(mark.get("from"))
            return {**mark, "name": peer["name"] if peer else "?"} if peer else None

    def _merge(self, marks):
        """Garde la plus récente de chaque vidéo. Une date dans le futur (horloge déréglée) compte pour maintenant."""
        latest = time.time() + 60
        for key, mark in marks.items():
            try:
                clean = {"position": max(0.0, float(mark["position"])), "duration": max(0.0, float(mark.get("duration") or 0)),
                         "date": min(float(mark["date"]), latest), "audio": str(mark.get("audio") or "")[:20],
                         "subtitles": str(mark.get("subtitles") or "")[:20], "from": str(mark.get("from") or "")[:32]}
            except (KeyError, TypeError, ValueError, AttributeError):
                continue
            if not isinstance(key, str) or not key or len(key) > 300 or not all(v == v and abs(v) < 1e12 for v in (clean["position"], clean["duration"], clean["date"])):
                continue
            known = self.marks.get(key)
            if not known or known["date"] < clean["date"]:
                self.marks[key] = clean
        if len(self.marks) > MARKS:
            recent = sorted(self.marks.items(), key=lambda item: item[1]["date"], reverse=True)[:MARKS]
            self.marks = dict(recent)

    def _save_marks(self):
        from faxel.core import config
        config.write_json_atomic(self.marks_path, {"marks": self.marks})

    def _on_sync(self, _who, request, _channel):
        with self._lock:
            marks = request.get("marks")
            self._merge(marks if isinstance(marks, dict) else {})
            self._save_marks()
            self.last_sync = time.time()
            return {"marks": self.marks}

    def sync(self):
        """Échange les reprises avec chaque appareil présent. Renvoie le nombre d'appareils joints."""
        with self._lock:
            peers = list(self.peers) if self.on else []
        reached = 0
        for who in peers:
            with self._lock:
                request = {"do": "sync", "marks": dict(self.marks)}
            try:
                reply = self.call(who, request)
            except LinkError:
                continue
            with self._lock:
                self._merge(reply.get("marks") if isinstance(reply.get("marks"), dict) else {})
                self._save_marks()
                self.last_sync = time.time()
            reached += 1
        return reached

