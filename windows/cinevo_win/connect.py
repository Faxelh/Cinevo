"""Cinevo Connect : le téléphone et le PC ensemble, sans compte ni serveur sur Internet.

Le PC affiche un QR code ; le téléphone (iPhone ou Android, avec son navigateur) l'ouvre et peut
  * envoyer un lien : la vidéo se télécharge sur le PC ;
  * regarder ou récupérer les vidéos et sons de la bibliothèque du PC.

Sécurité : éteint par défaut, actif seulement tant que Cinevo est ouvert, réservé au réseau local,
adresse secrète renouvelée à chaque activation. Le Coffre n'est jamais montré, et un fichier n'est
servi que s'il fait partie de la bibliothèque (aucun chemin n'est accepté depuis le téléphone).
"""

from __future__ import annotations

import hashlib
import hmac
import ipaddress
import json
import mimetypes
import os
import re
import secrets
import socket
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from PySide6.QtCore import QObject, Signal

from .i18n import L

MAX_BODY = 8192
CHUNK = 256 * 1024


def local_address():
    """Adresse du PC sur le réseau de la maison (aucun paquet n'est envoyé)."""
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


def parse_range(header, size):
    """(début, fin) inclus, None sans en-tête valable, False si hors du fichier."""
    match = re.fullmatch(r"bytes=(\d*)-(\d*)", (header or "").strip())
    if not match or not (match.group(1) or match.group(2)):
        return None
    first, last = match.groups()
    if first:
        start, end = int(first), int(last) if last else size - 1
    else:
        start, end = max(0, size - int(last)), size - 1
        if int(last) == 0:
            return False
    end = min(end, size - 1)
    return (start, end) if start <= end else False


class Connect(QObject):
    received = Signal(str, str)      # lien, « video » ou « audio » (émis vers l'interface)

    def __init__(self, engine):
        super().__init__()
        self.engine = engine
        self.server = None
        self.token = ""

    @property
    def running(self):
        return self.server is not None

    def url(self):
        return f"http://{local_address()}:{self.server.server_address[1]}/{self.token}/" if self.server else ""

    def start(self):
        if self.server:
            return
        self.token = secrets.token_urlsafe(18)
        server = ThreadingHTTPServer(("0.0.0.0", 0), self._handler())
        server.daemon_threads = True
        self.server = server
        threading.Thread(target=server.serve_forever, daemon=True, name="cinevo-connect").start()

    def stop(self):
        server, self.server, self.token = self.server, None, ""
        if server:
            threading.Thread(target=lambda: (server.shutdown(), server.server_close()), daemon=True).start()

    # -- bibliothèque -----------------------------------------------------

    def _ident(self, path, token):
        return hashlib.sha256(f"{token}\0{path}".encode("utf-8", "surrogatepass")).hexdigest()[:20]

    def files(self, token):
        """{numéro: élément} des fichiers partageables (le Coffre est toujours exclu)."""
        library = self.engine.library or {}
        hidden = {item.get("filepath") for item in library.get("vault") or []}
        result = {}
        for entry in library.get("entries") or []:
            path = entry.get("filepath") or ""
            if path and path not in hidden and entry.get("exists", True):
                result[self._ident(path, token)] = entry
        return result

    # -- serveur ----------------------------------------------------------

    def _handler(connect):  # noqa: N805
        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            server_version = "Cinevo"
            sys_version = ""
            timeout = 60

            def log_message(self, *_args):
                pass

            def _route(self):
                """Partie de l'adresse après le code secret, ou None (réponse déjà envoyée)."""
                path = urllib.parse.urlsplit(self.path).path
                token, _, rest = path.lstrip("/").partition("/")
                live = connect.token
                allowed = (bool(live) and is_local(self.client_address[0])
                           and hmac.compare_digest(token.encode("utf-8", "replace"), live.encode()))
                if not allowed:
                    self.close_connection = True
                    self._send(404, b"", "text/plain")
                    return None
                return rest

            def _send(self, status, body, kind):
                self.send_response(status)
                self.send_header("Content-Type", kind)
                self.send_header("Content-Length", str(len(body)))
                self._safety()
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(body)

            def _safety(self):
                self.send_header("Cache-Control", "no-store")
                self.send_header("Referrer-Policy", "no-referrer")
                self.send_header("X-Content-Type-Options", "nosniff")
                self.send_header("X-Frame-Options", "DENY")
                self.send_header("Content-Security-Policy",
                                 "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; "
                                 "connect-src 'self'; media-src 'self'")

            def _json(self, value, status=200):
                self._send(status, json.dumps(value, ensure_ascii=False).encode("utf-8", "replace"),
                           "application/json; charset=utf-8")

            def do_HEAD(self):
                self.do_GET()

            def do_GET(self):
                rest = self._route()
                if rest is None:
                    return
                if rest == "":
                    self._send(200, page().encode("utf-8"), "text/html; charset=utf-8")
                elif rest == "list":
                    self._json([{"id": ident, "title": e.get("title") or os.path.basename(e["filepath"]),
                                 "audio": e.get("media_type") == "audio", "size": e.get("filesize") or 0}
                                for ident, e in list(connect.files(connect.token).items())[:2000]])
                elif rest.startswith("file/"):
                    self._file(rest[5:])
                else:
                    self._send(404, b"", "text/plain")

            def _file(self, ident):
                entry = connect.files(connect.token).get(ident)
                try:
                    handle = open(entry["filepath"], "rb") if entry else None
                except OSError:
                    handle = None
                if handle is None:
                    self._send(404, b"", "text/plain")
                    return
                with handle:
                    size = os.fstat(handle.fileno()).st_size
                    span = parse_range(self.headers.get("Range"), size)
                    if span is False:
                        self.send_response(416)
                        self.send_header("Content-Range", f"bytes */{size}")
                        self.send_header("Content-Length", "0")
                        self.end_headers()
                        return
                    start, end = span or (0, size - 1)
                    name = os.path.basename(entry["filepath"])
                    self.send_response(206 if span else 200)
                    self.send_header("Content-Type", mimetypes.guess_type(name)[0] or "application/octet-stream")
                    self.send_header("Accept-Ranges", "bytes")
                    self.send_header("Content-Length", str(max(0, end - start + 1)))
                    if span:
                        self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
                    if urllib.parse.urlsplit(self.path).query == "dl":
                        self.send_header("Content-Disposition",
                                         "attachment; filename*=UTF-8''" + urllib.parse.quote(name, safe="", errors="replace"))
                    self._safety()
                    self.end_headers()
                    if self.command == "HEAD":
                        return
                    handle.seek(start)
                    left = end - start + 1
                    try:
                        while left > 0 and connect.running:
                            data = handle.read(min(CHUNK, left))
                            if not data:
                                break
                            self.wfile.write(data)
                            left -= len(data)
                    except OSError:
                        pass      # le téléphone a fermé la page ou avancé dans la vidéo
                    if left > 0:
                        self.close_connection = True

            def do_POST(self):
                rest = self._route()
                if rest is None:
                    return
                try:
                    length = int(self.headers.get("Content-Length") or 0)
                except ValueError:
                    length = -1
                if rest != "send" or not 0 < length <= MAX_BODY:
                    self.close_connection = True
                    self._send(400, b"", "text/plain")
                    return
                try:
                    data = json.loads(self.rfile.read(length).decode("utf-8"))
                    match = re.search(r"https?://[^\s<>\"']+", str(data.get("url") or ""))
                    media = "audio" if data.get("media") == "audio" else "video"
                except (ValueError, AttributeError):
                    match = None
                if not match:
                    self._json({"ok": False}, 400)
                    return
                connect.received.emit(match.group(0), media)
                self._json({"ok": True})

        return Handler


def page():
    words = {"send": L("Envoyer au PC"), "video": L("Vidéo"), "audio": L("Son"), "link": L("Collez un lien à télécharger"),
             "sent": L("Envoyé : le téléchargement démarre sur le PC."), "bad": L("Lien introuvable dans ce texte."),
             "gone": L("Le PC ne répond plus : rouvrez Cinevo Connect et rescannez le code."),
             "library": L("Bibliothèque du PC"), "search": L("Rechercher"), "save": L("Récupérer")}
    data = json.dumps(words, ensure_ascii=False).replace("<", "\\u003c")
    return PAGE.replace("__WORDS__", data)


PAGE = """<!doctype html><html><head><meta charset="utf-8"><title>Cinevo</title>
<meta name="viewport" content="width=device-width,initial-scale=1"><style>
:root{color-scheme:dark}*{box-sizing:border-box}
body{margin:0;background:#0e0f13;color:#f2f3f5;font:16px system-ui,sans-serif;padding:18px 16px 40px;max-width:640px;margin:auto}
h1{font-size:24px;margin:4px 0 16px}h2{font-size:18px;margin:28px 0 10px}
input{width:100%;padding:14px;border-radius:12px;border:1px solid #2a2d36;background:#17191f;color:inherit;font-size:16px}
.row{display:flex;gap:10px;margin-top:10px}button,.b{flex:1;border:0;border-radius:12px;padding:13px;font-size:16px;font-weight:600;
background:#20232b;color:#fff;text-align:center;text-decoration:none}.p{background:#0f9488}
#m{min-height:22px;margin-top:10px;color:#5eead4}.i{background:#17191f;border-radius:14px;padding:12px;margin-top:10px}
.t{overflow-wrap:anywhere;margin-bottom:8px}video,audio{width:100%;border-radius:10px;margin-bottom:8px}
</style></head><body><h1>Cinevo</h1><input id="u" type="text" inputmode="url" autocomplete="off">
<div class="row"><button class="p" id="v"></button><button id="a"></button></div><div id="m" role="status"></div>
<h2 id="lt"></h2><input id="q" type="search"><div id="l"></div><script>
const W=__WORDS__,$=i=>document.getElementById(i);let all=[];
$('u').placeholder=W.link;$('v').textContent=W.send+' · '+W.video;$('a').textContent=W.send+' · '+W.audio;
$('lt').textContent=W.library;$('q').placeholder=W.search;
async function send(media){try{const r=await fetch('send',{method:'POST',body:JSON.stringify({url:$('u').value,media})});
if(r.ok){$('m').textContent=W.sent;$('u').value=''}else $('m').textContent=r.status==400?W.bad:W.gone}catch(e){$('m').textContent=W.gone}}
$('v').onclick=()=>send('video');$('a').onclick=()=>send('audio');
function draw(){const q=$('q').value.toLowerCase(),l=$('l');l.textContent='';
all.filter(e=>e.title.toLowerCase().includes(q)).slice(0,100).forEach(e=>{const d=document.createElement('div');d.className='i';
const t=document.createElement('div');t.className='t';t.textContent=(e.audio?'\\u266a ':'\\u25b6 ')+e.title;
const r=document.createElement('div');r.className='row';const p=document.createElement('button');p.textContent=e.audio?'\\u266a':'\\u25b6';
p.onclick=()=>{const v=document.createElement(e.audio?'audio':'video');v.controls=true;v.playsInline=true;v.src='file/'+e.id;t.after(v);p.remove();v.play().catch(()=>{})};
const s=document.createElement('a');s.className='b';s.textContent=W.save;s.href='file/'+e.id+'?dl';r.append(p,s);d.append(t,r);l.append(d)})}
$('q').oninput=draw;fetch('list').then(r=>r.json()).then(j=>{all=j;draw()}).catch(()=>{$('m').textContent=W.gone});
</script></body></html>"""
