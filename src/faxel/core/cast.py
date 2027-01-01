"""Regarder sur la TV : Google Cast, sans bibliothèque à installer.

Le téléphone (ou le PC) parle au Chromecast de la TV, et lui prête ses fichiers par un petit serveur ouvert sur le
Wi-Fi le temps de la diffusion. Chaque adresse contient un secret, et seuls les fichiers envoyés sont servis."""

import concurrent.futures
import http.server
import json
import logging
import mimetypes
import os
import re
import secrets
import selectors
import socket
import socketserver
import ssl
import struct
import threading
import time
import urllib.request

from faxel.core import link

log = logging.getLogger("faxel.cast")

PORT = 8009
RECEIVER = "CC1AD845"
CONNECTION = "urn:x-cast:com.google.cast.tp.connection"
HEARTBEAT = "urn:x-cast:com.google.cast.tp.heartbeat"
CONTROL = "urn:x-cast:com.google.cast.receiver"
MEDIA = "urn:x-cast:com.google.cast.media"
REPEATS = {"off": "REPEAT_OFF", "one": "REPEAT_SINGLE", "all": "REPEAT_ALL"}
LIMIT = 200
TYPES = {".mp4": "video/mp4", ".m4v": "video/mp4", ".mov": "video/mp4", ".mkv": "video/x-matroska", ".webm": "video/webm",
         ".m4a": "audio/mp4", ".mp3": "audio/mpeg", ".aac": "audio/aac", ".flac": "audio/flac", ".wav": "audio/wav", ".ogg": "audio/ogg",
         ".opus": "audio/ogg", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png", ".webp": "image/webp"}


class CastError(Exception):
    """Le message est une clé que l'application traduit."""


# ----------------------------------------------------------------------
# Messages (Protocol Buffers, le strict nécessaire)
# ----------------------------------------------------------------------

def _varint(value):
    out = bytearray()
    while value > 127:
        out.append(value & 127 | 128)
        value >>= 7
    out.append(value)
    return bytes(out)


def _read_varint(data, at):
    value = shift = 0
    while True:
        byte = data[at]
        at += 1
        value |= (byte & 127) << shift
        if byte < 128:
            return value, at
        shift += 7
        if shift > 63:
            raise ValueError("nombre trop long")


def encode(source, target, namespace, text):
    out = b"\x08\x00"
    for field, value in ((2, source), (3, target), (4, namespace)):
        raw = value.encode()
        out += _varint(field << 3 | 2) + _varint(len(raw)) + raw
    raw = text.encode()
    return out + b"\x28\x00" + _varint(6 << 3 | 2) + _varint(len(raw)) + raw


def decode(data):
    """(source, destination, espace, texte)"""
    fields, at = {}, 0
    while at < len(data):
        key, at = _read_varint(data, at)
        kind = key & 7
        if kind == 0:
            _value, at = _read_varint(data, at)
        elif kind == 2:
            size, at = _read_varint(data, at)
            if at + size > len(data):
                raise ValueError("message coupé")
            fields[key >> 3] = data[at:at + size]
            at += size
        else:
            raise ValueError("champ inattendu")
    return tuple(fields.get(n, b"").decode("utf-8", "replace") for n in (2, 3, 4, 6))


# ----------------------------------------------------------------------
# Serveur des fichiers
# ----------------------------------------------------------------------

class _Shelf(http.server.ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, host):
        super().__init__((host, 0), _Page)
        self.items = {}                 # secret : (chemin ou texte, type)


    def server_bind(self):
        # Sans chercher le nom de l'appareil : sur iPhone et Mac, cette recherche bloque plusieurs secondes.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


class _Page(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 60

    def log_message(self, *_args):
        pass

    def do_HEAD(self):
        self._serve(False)

    def do_GET(self):
        self._serve(True)

    def do_OPTIONS(self):
        self._answer(204, {"Access-Control-Allow-Headers": "Range, Content-Type", "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS"}, 0)

    def _answer(self, code, headers, size):
        self.send_response(code)
        # Le lecteur de la TV est une page web : sans cet accord, il refuse les sous-titres.
        for name, value in {"Access-Control-Allow-Origin": "*", "Access-Control-Expose-Headers": "Content-Range, Content-Length",
                            "Content-Length": str(size), **headers}.items():
            self.send_header(name, value)
        self.end_headers()

    def _serve(self, body):
        item = self.server.items.get(self.path.split("?")[0].strip("/").split("/")[0])
        if item is None or not link.is_local(self.client_address[0]):
            return self._answer(404, {}, 0)
        what, kind = item
        if isinstance(what, bytes):
            self._answer(200, {"Content-Type": kind}, len(what))
            if body:
                self.wfile.write(what)
            return None
        try:
            size = os.path.getsize(what)
            handle = open(what, "rb")
        except OSError:
            return self._answer(404, {}, 0)
        with handle:
            first, last, code = 0, size - 1, 200
            headers = {"Content-Type": kind, "Accept-Ranges": "bytes"}
            asked = re.match(r"bytes=(\d*)-(\d*)$", self.headers.get("Range") or "")
            if asked and (asked[1] or asked[2]):
                if asked[1]:
                    first, last = int(asked[1]), min(int(asked[2] or last), last)
                else:
                    first = max(0, size - int(asked[2]))
                if first > last:
                    return self._answer(416, {"Content-Range": f"bytes */{size}"}, 0)
                code, headers["Content-Range"] = 206, f"bytes {first}-{last}/{size}"
            self._answer(code, headers, last - first + 1)
            if not body:
                return None
            handle.seek(first)
            left = last - first + 1
            try:
                while left:
                    block = handle.read(min(262_144, left))
                    if not block:
                        break
                    self.wfile.write(block)
                    left -= len(block)
            except OSError:
                self.close_connection = True                # la TV a sauté ailleurs
        return None


def webvtt(cues):
    """[[début, fin, texte]] en secondes → WebVTT en UTF-8 (chinois, japonais, coréen et deux langues compris)."""
    def clock(seconds):
        ms = max(0, int(round(float(seconds) * 1000)))
        return f"{ms // 3600000:02d}:{ms // 60000 % 60:02d}:{ms // 1000 % 60:02d}.{ms % 1000:03d}"
    out = ["WEBVTT", ""]
    for start, end, text in cues:
        text = "\n".join(line.strip() for line in str(text).replace("-->", "→").splitlines() if line.strip())
        text = text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
        if text and end > start:
            out += [f"{clock(start)} --> {clock(end)}", text, ""]
    return "\n".join(out).encode("utf-8")


# ----------------------------------------------------------------------
# Trouver les TV
# ----------------------------------------------------------------------

def _name(host):
    try:
        with urllib.request.urlopen(f"http://{host}:8008/setup/eureka_info?params=name", timeout=2) as answer:
            name = json.loads(answer.read(20_000)).get("name")
            return str(name)[:60] if name else ""
    except (OSError, ValueError, AttributeError):
        return ""


def find(port=PORT):
    """[{host, name}] : les appareils Cast du Wi-Fi."""
    def look(host):
        try:
            with socket.create_connection((host, port), timeout=1.2):
                pass
        except OSError:
            return None
        return {"host": host, "name": _name(host) or f"Google Cast ({host})"}
    with concurrent.futures.ThreadPoolExecutor(48) as pool:
        return sorted((d for d in pool.map(look, link.neighbours(link.local_address())) if d), key=lambda d: d["name"].lower())


# ----------------------------------------------------------------------
# Diffusion
# ----------------------------------------------------------------------

class _Line:
    """Connexion chiffrée partagée entre le fil qui écoute et ceux qui parlent : jamais deux opérations à la fois,
    et aucune n'attend en gardant la place (une connexion TLS ne supporte pas mieux)."""

    SILENCE = 40                                    # la TV répond au moins à chaque « toujours là ? »

    def __init__(self, sock):
        sock.setblocking(False)
        self._sock, self._io, self._talk, self._rest, self.closed = sock, threading.Lock(), threading.Lock(), b"", False

    def _ready(self, event, seconds):
        with selectors.DefaultSelector() as selector:
            selector.register(self._sock, event)
            return bool(selector.select(seconds))

    def read(self, size):
        last = time.monotonic()
        while len(self._rest) < size:
            if self.closed:
                raise OSError("fermé")
            try:
                with self._io:
                    block = self._sock.recv(65536)
            except (ssl.SSLWantReadError, ssl.SSLWantWriteError, BlockingIOError):
                if time.monotonic() - last > self.SILENCE:
                    raise OSError("plus de réponse") from None
                self._ready(selectors.EVENT_READ, 0.5)
                continue
            if not block:
                raise OSError("connexion fermée")
            self._rest += block
            last = time.monotonic()
        out, self._rest = self._rest[:size], self._rest[size:]
        return out

    def write(self, data):
        end = time.monotonic() + 10
        with self._talk:                            # un message entier à la fois
            while data:
                if self.closed or time.monotonic() > end:
                    raise OSError("fermé")
                try:
                    with self._io:
                        sent = self._sock.send(data)
                    data = data[sent:]
                except ssl.SSLWantReadError:
                    self._ready(selectors.EVENT_READ, 0.2)
                except (ssl.SSLWantWriteError, BlockingIOError):
                    self._ready(selectors.EVENT_WRITE, 0.2)

    def close(self):
        self.closed = True
        with self._io:
            self._sock.close()


class Cast:
    def __init__(self):
        self._lock = threading.RLock()
        self._busy = threading.Lock()               # un ordre à la fois
        self._orders = concurrent.futures.ThreadPoolExecutor(1, "cinevo-cast-ordres")
        self._reset()

    def _reset(self):
        self.phase, self.failure, self.host, self.name = "idle", "", "", ""
        self._sock = self._shelf = None
        self._transport = self._session = None
        self._media, self._at, self._volume, self._muted = {}, time.monotonic(), 0.0, False
        self._queue, self._waiting, self._ident = [], {}, 0
        self._turn = object()

    # -- état ----------------------------------------------------------------------

    def status(self):
        with self._lock:
            media = self._media
            playing = media.get("playerState") == "PLAYING"
            position = float(media.get("currentTime") or 0)
            if playing:
                position += (time.monotonic() - self._at) * float(media.get("playbackRate") or 1)
            detail = media.get("media") or {}
            duration = float(detail.get("duration") or 0)
            current = next((n for n, item in enumerate(self._queue) if item["id"] == media.get("currentItemId")), 0)
            active = set(media.get("activeTrackIds") or [])
            item = self._queue[current] if self._queue else {}
            return {"phase": self.phase, "failure": self.failure, "host": self.host, "name": self.name,
                    "state": media.get("playerState") or "", "position": min(position, duration) if duration else position, "duration": duration,
                    "volume": self._volume, "muted": self._muted, "index": current,
                    "repeat": next((k for k, v in REPEATS.items() if v == media.get("repeatMode")), "off"),
                    "queue": [{"title": i["title"], "path": i["path"]} for i in self._queue],
                    "subtitles": [{"id": t["id"], "name": t["name"], "on": t["id"] in active} for t in item.get("tracks", [])],
                    "audio": [{"id": t["trackId"], "name": t.get("name") or t.get("language") or str(t["trackId"]), "on": t["trackId"] in active}
                              for t in detail.get("tracks") or [] if t.get("type") == "AUDIO"]}

    def _fail(self, turn, reason):
        with self._lock:
            if self._turn is not turn or self.phase in ("idle", "failed"):
                return
            self.phase, self.failure = "failed", reason
        self._close()

    def _close(self):
        with self._lock:
            sock, self._sock, shelf, self._shelf = self._sock, None, self._shelf, None
            waiting, self._waiting = self._waiting, {}
        for box in waiting.values():
            box["event"].set()
        if sock:
            try:
                sock.close()
            except OSError:
                pass
        if shelf:
            threading.Thread(target=lambda: (shelf.shutdown(), shelf.server_close()), daemon=True).start()

    # -- conversation -----------------------------------------------------------------

    def _send(self, namespace, target, value):
        data = encode("sender-cinevo", target, namespace, json.dumps(value))
        sock = self._sock
        if sock is None:
            raise CastError("coupé")
        try:
            sock.write(struct.pack(">I", len(data)) + data)
        except (OSError, ValueError, KeyError) as error:
            raise CastError("coupé") from error

    def _ask(self, namespace, target, value, timeout=15):
        box = {"event": threading.Event(), "answer": None}
        with self._lock:
            self._ident += 1
            ident = self._ident
            self._waiting[ident] = box
        self._send(namespace, target, {**value, "requestId": ident})
        box["event"].wait(timeout)
        with self._lock:
            self._waiting.pop(ident, None)
        if box["answer"] is None:
            raise CastError("coupé" if self._sock is None else "muet")
        return box["answer"]

    def _listen(self, turn, sock):
        try:
            while True:
                size = struct.unpack(">I", sock.read(4))[0]
                if size > 1 << 20:
                    raise ValueError("message trop long")
                source, _target, namespace, text = decode(sock.read(size))
                value = json.loads(text) if text.startswith("{") else {}
                if namespace == HEARTBEAT and value.get("type") == "PING":
                    self._send(HEARTBEAT, source, {"type": "PONG"})
                elif namespace == CONNECTION and value.get("type") == "CLOSE" and source == self._transport:
                    return self._fail(turn, "pris")                 # une autre app a pris la TV, ou elle a fermé le lecteur
                elif namespace in (CONTROL, MEDIA):
                    self._learn(value)
                    with self._lock:
                        box = self._waiting.get(value.get("requestId"))
                    if box:
                        box["answer"] = value
                        box["event"].set()
        except (OSError, ValueError, KeyError, IndexError, CastError, struct.error) as error:
            log.info("Diffusion coupée : %r", error)
            self._fail(turn, "coupé")
        return None

    def _learn(self, value):
        with self._lock:
            if value.get("type") == "RECEIVER_STATUS":
                status = value.get("status") or {}
                volume = status.get("volume") or {}
                self._volume, self._muted = float(volume.get("level") or 0), bool(volume.get("muted"))
                app = next((a for a in status.get("applications") or [] if a.get("appId") == RECEIVER), None)
                if app:
                    self._transport, self._session = app.get("transportId"), app.get("sessionId")
            elif value.get("type") == "MEDIA_STATUS" and value.get("status"):
                fresh = value["status"][0]
                # La fiche du film n'est envoyée que lorsqu'elle change.
                self._media = {**self._media, **fresh}
                if "activeTrackIds" not in fresh:
                    self._media["activeTrackIds"] = []
                self._at = time.monotonic()

    def _beat(self, turn):
        while self._turn is turn and self._sock is not None:
            try:
                self._send(HEARTBEAT, "receiver-0", {"type": "PING"})
            except CastError:
                return self._fail(turn, "coupé")
            time.sleep(5)
        return None

    # -- ordres --------------------------------------------------------------------------

    def start(self, host, name, items, index=0, position=0.0, repeat="off", port=PORT):
        """`items` : [{path, title, duration, subtitles: [{name, language, cues, on}]}]. Rend la main tout de suite."""
        self.stop()
        with self._lock:
            self.phase, self.host, self.name = "connecting", host, name or host
            turn = self._turn
        threading.Thread(target=self._begin, args=(turn, host, port, items[:LIMIT], index, position, repeat), daemon=True, name="cinevo-cast").start()

    def _begin(self, turn, host, port, items, index, position, repeat):
        try:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            context.check_hostname, context.verify_mode = False, ssl.CERT_NONE      # un Chromecast signe son propre certificat
            raw = socket.create_connection((host, port), timeout=6)
            mine = raw.getsockname()[0]
            sock = _Line(context.wrap_socket(raw))
            shelf = _Shelf(mine)
            with self._lock:
                if self._turn is not turn:
                    sock.close()
                    shelf.server_close()
                    return
                self._sock, self._shelf = sock, shelf
            threading.Thread(target=shelf.serve_forever, daemon=True, name="cinevo-etagere").start()
            threading.Thread(target=self._listen, args=(turn, sock), daemon=True, name="cinevo-cast-lecture").start()
            self._send(CONNECTION, "receiver-0", {"type": "CONNECT"})
            threading.Thread(target=self._beat, args=(turn,), daemon=True).start()
            self._ask(CONTROL, "receiver-0", {"type": "LAUNCH", "appId": RECEIVER}, 20)
            for _ in range(12):
                if self._transport:
                    break
                time.sleep(0.5)
                self._ask(CONTROL, "receiver-0", {"type": "GET_STATUS"})
            if not self._transport:
                raise CastError("muet")
            self._send(CONNECTION, self._transport, {"type": "CONNECT"})
            entries = [self._entry(n, item) for n, item in enumerate(items)]
            with self._lock:
                self._queue = entries
            index = index if 0 <= index < len(entries) else 0
            answer = self._ask(MEDIA, self._transport, {
                "type": "QUEUE_LOAD", "items": [entry["sent"] for entry in entries], "startIndex": index, "currentTime": position,
                "repeatMode": REPEATS.get(repeat, "REPEAT_OFF")}, 30)
            if answer.get("type") != "MEDIA_STATUS":
                raise CastError("format")
            # La TV numérote la file elle-même, dans le même ordre.
            try:
                numbers = self._ask(MEDIA, self._transport, {"type": "QUEUE_GET_ITEM_IDS", "mediaSessionId": self._media.get("mediaSessionId")}, 5).get("itemIds")
            except CastError:
                numbers = None
            if isinstance(numbers, list) and len(numbers) == len(entries):
                with self._lock:
                    for entry, number in zip(entries, numbers):
                        entry["id"] = number
            with self._lock:
                if self._turn is turn and self.phase == "connecting":
                    self.phase = "casting"
        except CastError as error:
            self._fail(turn, str(error))
        except (OSError, ValueError, KeyError) as error:
            log.info("Diffusion impossible : %s", error)
            self._fail(turn, "injoignable")

    def _share(self, what, kind, suffix):
        secret = secrets.token_urlsafe(18)
        self._shelf.items[secret] = (what, kind)
        host, port = self._shelf.server_address[:2]
        return f"http://{host}:{port}/{secret}/{suffix}"

    def _entry(self, number, item):
        path = item["path"]
        extension = os.path.splitext(path)[1].lower()
        kind = TYPES.get(extension) or mimetypes.guess_type(path)[0] or "video/mp4"
        title = str(item.get("title") or os.path.splitext(os.path.basename(path))[0])[:200]
        tracks, active = [], []
        for n, subtitle in enumerate((item.get("subtitles") or [])[:12], start=101):
            tracks.append({"id": n, "name": str(subtitle.get("name") or n)[:80], "language": str(subtitle.get("language") or "und")[:12],
                           "url": self._share(webvtt(subtitle.get("cues") or []), "text/vtt; charset=utf-8", "s.vtt")})
            if subtitle.get("on"):
                active = [n]
        media = {"contentId": self._share(path, kind, "v" + extension), "contentType": kind, "streamType": "BUFFERED",
                 "metadata": {"metadataType": 3 if kind.startswith("audio") else 0, "title": title}}
        if item.get("duration"):
            media["duration"] = float(item["duration"])
        if tracks:
            media["tracks"] = [{"trackId": t["id"], "type": "TEXT", "subtype": "SUBTITLES", "trackContentId": t["url"],
                                "trackContentType": "text/vtt", "name": t["name"], "language": t["language"]} for t in tracks]
            media["textTrackStyle"] = {"backgroundColor": "#00000000", "foregroundColor": "#FFFFFFFF", "edgeType": "OUTLINE",
                                       "edgeColor": "#000000FF", "fontScale": 1.1}
        return {"id": number + 1, "title": title, "path": path, "tracks": tracks,
                "sent": {"autoplay": True, "preloadTime": 10, "media": media, "activeTrackIds": active}}

    def later(self, what, value=None):
        """L'ordre part tout de suite, dans l'ordre des touches, sans faire attendre l'application."""
        self._orders.submit(self.order, what, value)

    def order(self, what, value=None):
        """play, pause, seek, volume, mute, next, previous, jump, remove, repeat, subtitle, audio."""
        with self._busy:
            if self.phase != "casting":
                return
            try:
                self._order(what, value)
            except CastError as error:
                log.info("Ordre Cast refusé (%s) : %s", what, error)

    def _order(self, what, value):
        session = {"mediaSessionId": self._media.get("mediaSessionId")}

        def tell(kind, **more):
            return self._ask(MEDIA, self._transport, {"type": kind, **session, **more}, 8)
        if what in ("play", "pause"):
            tell(what.upper())
        elif what == "seek":
            tell("SEEK", currentTime=max(0.0, float(value)), resumeState="PLAYBACK_START")
        elif what == "volume":
            self._ask(CONTROL, "receiver-0", {"type": "SET_VOLUME", "volume": {"level": min(1.0, max(0.0, float(value)))}}, 8)
        elif what == "mute":
            self._ask(CONTROL, "receiver-0", {"type": "SET_VOLUME", "volume": {"muted": bool(value)}}, 8)
        elif what in ("next", "previous"):
            tell("QUEUE_UPDATE", jump=1 if what == "next" else -1)
        elif what == "jump":
            with self._lock:
                item = self._queue[int(value)]["id"] if 0 <= int(value) < len(self._queue) else None
            if item:
                tell("QUEUE_UPDATE", currentItemId=item)
        elif what == "remove":
            with self._lock:
                wanted = self._queue[int(value)] if 0 <= int(value) < len(self._queue) and len(self._queue) > 1 else None
            if wanted and tell("QUEUE_REMOVE", itemIds=[wanted["id"]]).get("type") == "MEDIA_STATUS":
                with self._lock:
                    self._queue = [i for i in self._queue if i["id"] != wanted["id"]]
        elif what == "repeat":
            tell("QUEUE_UPDATE", repeatMode=REPEATS.get(value, "REPEAT_OFF"))
        elif what in ("subtitle", "audio"):
            with self._lock:
                audio = {t["trackId"] for t in (self._media.get("media") or {}).get("tracks") or [] if t.get("type") == "AUDIO"}
                active = list(self._media.get("activeTrackIds") or [])
            kept = [t for t in active if (t in audio) != (what == "audio")]
            tell("EDIT_TRACKS_INFO", activeTrackIds=kept + ([int(value)] if value else []))

    def stop(self):
        """Arrête la diffusion et referme le serveur des fichiers."""
        with self._lock:
            session, live = self._session, self._sock is not None and self.phase == "casting"
        if live and session:
            try:
                self._send(CONTROL, "receiver-0", {"type": "STOP", "sessionId": session, "requestId": 0})
                time.sleep(0.2)
            except CastError:
                pass
        self._close()
        with self._lock:
            self._reset()
