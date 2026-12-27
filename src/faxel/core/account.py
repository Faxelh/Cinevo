"""Cinevo Pro : le compte (facultatif) et les amis, pour les trois apps.

Sans compte, rien de ce fichier ne touche au réseau. Le serveur est Supabase ; la clé ci-dessous est
publique par nature : elle n'ouvre rien sans être connecté, et tout passe par la fonction « cinevo »
(voir supabase/cinevo_pro.sql), qui vérifie qui demande quoi.

Le jeton qui garde la session n'est jamais écrit ici : chaque réponse le donne à l'app (« session ») quand il
change, et l'app le range dans le trousseau du système.
"""

import json
import logging
import os
import re
import secrets
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

from . import config

log = logging.getLogger("faxel.compte")

BASE = "https://alsehtonnrpptsdigvdb.supabase.co"
KEY = "sb_publishable_hWaYk6Wfes2BXcPDgiu2xw_85agtmek"
SOCIAL = {"me", "save_profile", "delete", "search", "friends", "feed", "post", "unpost", "ask", "accept",
          "remove", "block", "unblock", "report", "share_top", "circle", "friend",
          "social", "react", "suggest", "dismiss", "mood", "comment", "uncomment", "poll", "vote", "unpoll"}
HANDLE = re.compile(r"@?[a-z0-9_.]{3,24}")

_lock = threading.RLock()
_state = {"access": "", "refresh": "", "until": 0.0, "email": ""}


class AccountError(Exception):
    """`code` : un mot que chaque app traduit."""

    def __init__(self, code):
        super().__init__(code)
        self.code = code


def _send(path, body, token=None, method="POST"):
    from faxel.core import net
    headers = {"apikey": KEY, "Content-Type": "application/json", "User-Agent": "Cinevo"}
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(BASE + path, data=json.dumps(body).encode(), headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=25, context=net.ssl_context()) as answer:
            data = answer.read(4 * 1024 * 1024)
            return answer.status, json.loads(data) if data else {}
    except urllib.error.HTTPError as error:
        try:
            value = json.loads(error.read(65536) or b"{}")
        except ValueError:
            value = {}
        return error.code, value if isinstance(value, dict) else {}
    except Exception as error:  # noqa: BLE001
        log.info("Serveur injoignable : %s", type(error).__name__)
        raise AccountError("reseau") from None


def _failure(status, value):
    code = str(value.get("error_code") or value.get("code") or value.get("error") or "")
    known = {"invalid_credentials": "identifiants", "invalid_grant": "identifiants", "email_not_confirmed": "a_confirmer",
             "user_already_exists": "deja_inscrit", "email_exists": "deja_inscrit", "weak_password": "mot_de_passe",
             "email_address_invalid": "email", "validation_failed": "email", "signup_disabled": "ferme",
             "over_email_send_rate_limit": "patience", "over_request_rate_limit": "patience", "user_banned": "suspendu",
             "otp_expired": "lien_expire", "same_password": "meme_mot_de_passe", "bad_jwt": "connexion"}
    if code in known:
        return AccountError(known[code])
    return AccountError("patience" if status == 429 else "serveur")


def _keep(value):
    _state.update(access=value["access_token"], refresh=value["refresh_token"],
                  until=time.time() + float(value.get("expires_in") or 3600) - 60,
                  email=(value.get("user") or {}).get("email") or _state["email"])


def _forget():
    _state.update(access="", refresh="", until=0.0, email="")


def _token():
    """Jeton valable, renouvelé si besoin. Une panne de réseau ne déconnecte jamais."""
    if not _state["refresh"]:
        raise AccountError("connexion")
    if not _state["access"] or time.time() >= _state["until"]:
        status, value = _send("/auth/v1/token?grant_type=refresh_token", {"refresh_token": _state["refresh"]})
        if status == 200 and value.get("access_token"):
            _keep(value)
        elif status in (400, 401, 403):
            _forget()
            raise AccountError("connexion")
        else:
            raise _failure(status, value)
    return _state["access"]


def _social(op, args):
    for attempt in (1, 2):
        status, value = _send("/rest/v1/rpc/cinevo", {"op": op, "args": args}, _token())
        if status == 401 and attempt == 1:
            _state["until"] = 0.0
            continue
        break
    if status != 200 or not isinstance(value, dict):
        raise _failure(status, value if isinstance(value, dict) else {})
    if value.get("error"):
        raise AccountError(str(value["error"]))
    if op == "delete":
        _forget()
    return value


def _credentials(args):
    email = str(args.get("email") or "").strip().lower()
    if "@" not in email or "." not in email.rpartition("@")[2] or len(email) > 254 or " " in email:
        raise AccountError("email")
    return email


def _who(args):
    """(e-mail, nom d'utilisateur) : ce que la personne a écrit pour se connecter. L'un des deux est vide."""
    text = str(args.get("email") or "").strip().lower()
    if "@" not in text[1:] and HANDLE.fullmatch(text):
        return "", text.lstrip("@")
    return _credentials(args), ""


def _by_handle(op, handle, password=""):
    """La fonction serveur retrouve l'e-mail sans jamais nous le montrer (voir supabase/functions/cinevo-connexion)."""
    return _send("/functions/v1/cinevo-connexion", {"op": op, "handle": handle, "password": password})


def _strong(password):
    password = str(password or "")
    if len(password) < 8:
        raise AccountError("mot_de_passe")
    return password


def _proof(args, kind):
    """Le lien reçu par e-mail (collé en entier) ou le code qu'il contient ouvre la session."""
    text = str(args.get("proof") or "").strip()
    body = {"type": kind}
    if re.fullmatch(r"\d{6,10}", text.replace(" ", "")):
        body.update(email=_credentials(args), token=text.replace(" ", ""))
    else:
        found = {}
        for _ in range(3):          # certaines messageries enveloppent le lien dans le leur
            parts = urllib.parse.urlsplit(text)
            found = urllib.parse.parse_qs(parts.query + "&" + parts.fragment)
            inner = next((v[0] for v in found.values() if v[0].startswith("https://")), "")
            if "token" in found or "token_hash" in found or not inner:
                break
            text = inner
        token = (found.get("token_hash") or found.get("token") or [""])[0]
        if not re.fullmatch(r"[A-Za-z0-9_-]{20,128}", token):
            raise AccountError("lien")
        body["token_hash"] = token
    status, value = _send("/auth/v1/verify", body)
    if status != 200 or not value.get("access_token"):
        raise AccountError("lien_expire") if status in (400, 401, 403, 422) else _failure(status, value)
    _keep(value)


def _change(values):
    status, value = _send("/auth/v1/user", values, _token(), "PUT")
    if status != 200:
        raise _failure(status, value)


def _check_password(args):
    """Avant un changement sensible : la personne redonne son mot de passe."""
    status, value = _send("/auth/v1/token?grant_type=password", {"email": _state["email"], "password": str(args.get("current") or "")})
    if status != 200 or not value.get("access_token"):
        raise _failure(status, value)
    _keep(value)


def _device():
    """Numéro au hasard de cette installation : les totaux de deux appareils s'ajoutent au lieu de se remplacer."""
    path = os.path.join(config.DATA_DIR, "cinevo-pro-appareil")
    try:
        with open(path, encoding="ascii") as handle:
            known = handle.read().strip()
        if re.fullmatch(r"[a-f0-9]{16}", known):
            return known
    except (OSError, UnicodeDecodeError):
        pass
    known = secrets.token_hex(8)
    try:
        os.makedirs(config.DATA_DIR, exist_ok=True)
        with open(path, "w", encoding="ascii") as handle:
            handle.write(known)
    except OSError:
        pass
    return known


def daily(events, now=None, days=30, most=300):
    """Lectures → temps et nombre par jour et par titre. Moins de 30 s ne compte pas ; ni chemin ni lien ne sort d'ici."""
    now = time.time() if now is None else now
    totals = {}
    for event in events or []:
        try:
            start, seconds, title = float(event["start"]), float(event["seconds"]), " ".join(str(event["title"]).split())[:160]
        except (KeyError, TypeError, ValueError):
            continue
        if seconds < 30 or not title or "://" in title or not now - days * 86400 < start <= now + 86400:
            continue
        key = (time.strftime("%Y-%m-%d", time.localtime(start)), bool(event.get("video")), title)
        known = totals.setdefault(key, [0.0, 0])
        known[0] += seconds
        known[1] += 1
    kept = sorted(totals.items(), key=lambda item: -item[1][0])[:most]
    return [{"day": day, "video": video, "title": title, "seconds": int(min(86400, seconds)), "plays": plays}
            for (day, video, title), (seconds, plays) in kept]


def _run(op, args):
    if op == "plays":
        return _social("plays", {"device": _device(), "items": daily(args.get("events"))})
    if op == "confirm":
        _proof(args, "signup")
        return _social("me", {})
    if op == "resend":
        status, value = _send("/auth/v1/resend", {"type": "signup", "email": _credentials(args)})
        if status != 200:
            raise _failure(status, value)
        return {"ok": True}
    if op == "reset":
        password = _strong(args.get("password"))
        _proof(args, "recovery")
        _change({"password": password})
        return _social("me", {})
    if op == "password":
        password = _strong(args.get("password"))
        _token()
        _check_password(args)
        _change({"password": password})
        return {"ok": True}
    if op == "change_email":
        email = _credentials(args)
        _token()
        _check_password(args)
        _change({"email": email})
        return {"ok": True}
    if op == "restore":
        if args.get("session"):
            _state.update(refresh=str(args["session"]), access="", until=0.0)
        return _social("me", {}) if _state["refresh"] else {"profile": None, "requests": 0}
    if op == "signup":
        email, password = _credentials(args), _strong(args.get("password"))
        if not args.get("agreed"):
            raise AccountError("conditions")
        status, value = _send("/auth/v1/signup", {"email": email, "password": password, "data": {"app": "cinevo"}})
        if status != 200:
            raise _failure(status, value)
        if value.get("access_token"):
            _keep(value)
            return _social("me", {})
        return {"confirm": email}
    if op == "login":
        email, handle = _who(args)
        password = str(args.get("password") or "")
        status, value = _by_handle("login", handle, password) if handle else \
            _send("/auth/v1/token?grant_type=password", {"email": email, "password": password})
        if status != 200 or not value.get("access_token"):
            raise _failure(status, value)
        _keep(value)
        return _social("me", {})
    if op == "recover":
        email, handle = _who(args)
        status, value = _by_handle("recover", handle) if handle else _send("/auth/v1/recover", {"email": email})
        if status != 200:
            raise _failure(status, value)
        return {"ok": True}
    if op == "logout":
        try:
            _send("/auth/v1/logout?scope=" + ("global" if args.get("everywhere") else "local"), {}, _token())
        except AccountError:
            pass
        _forget()
        return {"ok": True}
    if op in SOCIAL:
        return _social(op, {key: value for key, value in args.items() if key not in ("op", "password")})
    raise AccountError("operation")


def run(op, args):
    """Point d'entrée des apps. « session » n'est présent que s'il faut ranger une nouvelle valeur (vide = déconnecté)."""
    with _lock:
        before = args.get("session") if op == "restore" and args.get("session") else _state["refresh"]
        try:
            result = dict(_run(op, args))
        except AccountError as error:
            result = {"failure": error.code}
        if _state["refresh"] != before:
            result["session"] = _state["refresh"]
        result["signed"] = bool(_state["refresh"])
        result["email"] = _state["email"]
        return result
